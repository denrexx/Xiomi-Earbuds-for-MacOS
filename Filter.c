#include "Filter.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

// The audio thread owns all delay lines. Parameters are transferred as one atomic word.
typedef struct { double a1,a2,b; } Coeff;
typedef struct { double z1,z2; } Delay;
struct RCFilter {
    double rate, hz, blend;
    Delay delay[2][3];
    Coeff coeff[3];
    atomic_int setting, health;
    atomic_uint blocks, empty;
};
void RCSet(RCFilter *s,int hz,int order){
    if(hz>=20 && hz<=300) atomic_store(&s->setting,hz*2+(order==4));
}
RCFilter *RCNew(double rate,int hz,int order){
    RCFilter *s=calloc(1,sizeof *s);
    if(!s) return NULL;
    s->rate=rate; s->hz=hz; s->blend=(order==4);
    atomic_init(&s->blocks,0); atomic_init(&s->empty,0);
    atomic_init(&s->health,0); atomic_init(&s->setting,0);
    RCSet(s,hz,order);
    return s;
}
void RCFree(RCFilter *s){free(s);}
unsigned RCBlocks(RCFilter *s){return atomic_load(&s->blocks);}
unsigned RCEmpty(RCFilter *s){return atomic_load(&s->empty);}
int RCHealth(RCFilter *s){return atomic_load(&s->health);}
static Coeff highpass(double k,double invQ){
    double b=1/(1+k*invQ+k*k);
    return (Coeff){2*(k*k-1)*b,(1-k*invQ+k*k)*b,b};
}
static inline double run(double x,Coeff c,Delay *d){
    double y=c.b*x+d->z1;
    d->z1=-2*c.b*x-c.a1*y+d->z2;
    d->z2=c.b*x-c.a2*y;
    return y;
}
// The private aggregate places its tap after hardware input streams.
// Only use the stereo tap. Never route a separate microphone to playback.
static int stereo(const AudioBufferList *b,float **left,float **right,int *stride,int input){
    if(!b || !b->mNumberBuffers) return 0;
    unsigned count=b->mNumberBuffers, index=input ? count-1 : 0;
    AudioBuffer first=b->mBuffers[index];
    if(!first.mData || first.mDataByteSize==0) return 0;
    if(first.mNumberChannels==2){
        *stride=2; *left=first.mData; *right=*left+1;
    } else if(first.mNumberChannels==1 && count>=2){
        AudioBuffer other=b->mBuffers[input ? index-1 : 1];
        if(!other.mData || !other.mDataByteSize) return 0;
        if(other.mNumberChannels!=1 || other.mDataByteSize!=first.mDataByteSize) return -1;
        *stride=1;
        *left=input ? other.mData : first.mData;
        *right=input ? first.mData : other.mData;
    } else return -1;
    return first.mDataByteSize/(sizeof(float)*(*stride));
}
OSStatus RCRender(AudioDeviceID device,const AudioTimeStamp *now,const AudioBufferList *in,
                  const AudioTimeStamp *ti,AudioBufferList *out,const AudioTimeStamp *to,void *context){
    RCFilter *s=context;
    float *src[2],*dst[2]; int si,so;
    int n=stereo(in,src,src+1,&si,1), m=stereo(out,dst,dst+1,&so,0);
    if(n==0 || m!=n){
        if(out) for(unsigned i=0;i<out->mNumberBuffers;i++)
            if(out->mBuffers[i].mData) memset(out->mBuffers[i].mData,0,out->mBuffers[i].mDataByteSize);
        // Bluetooth startup can deliver an empty or partial cycle. Retry on
        // the next callback. A transient mismatch must not poison the session.
        atomic_fetch_add(&s->empty,1);
        atomic_store(&s->health,n<0 ? -1 : m<0 ? -2 : n==0 ? -3 : m==0 ? -4 : -5);
        return noErr;
    }
    int mode=atomic_load(&s->setting);
    double target=mode/2, blend=mode&1;
    for(int i=0;i<n;i++){
        if((i&31)==0){
            s->hz+=(target-s->hz)*fmin(1,32/(0.015*s->rate));
            double k=tan(M_PI*s->hz/s->rate);
            s->coeff[0]=highpass(k,M_SQRT2);
            s->coeff[1]=highpass(k,1.847759065);
            s->coeff[2]=highpass(k,0.765366865);
        }
        s->blend+=(blend-s->blend)/(0.008*s->rate);
        for(int ch=0;ch<2;ch++){
            Delay *d=s->delay[ch];
            double x=src[ch][si*i];
            if(!isfinite(x)) x=0;
            double y=run(x,s->coeff[0],d);
            double z=run(run(x,s->coeff[1],d+1),s->coeff[2],d+2);
            double v=y+s->blend*(z-y);
            dst[ch][so*i]=(float)fmax(-1,fmin(1,v));
        }
    }
    atomic_fetch_add(&s->blocks,1);
    atomic_store(&s->health,1);
    return noErr;
}
