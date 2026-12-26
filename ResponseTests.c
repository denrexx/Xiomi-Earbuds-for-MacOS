#include "Filter.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void){
    float in[2*256],out[2*256];
    AudioBufferList a={1,{{2,sizeof(in),in}}}, b={1,{{2,sizeof(out),out}}};
    int count=0;
    for(int fs=44100;fs<=48000;fs+=3900)
    for(int order=2;order<=4;order+=2)
    for(int fc=20;fc<=300;fc+=70)
    for(int f=25;f<=1600;f*=2){
        RCFilter *filter=RCNew(fs,fc,order);
        double x=0,y=0;
        for(int t=0;t<400;t++){
            for(int i=0;i<256;i++){
                in[i*2]=0.2*sin(2*M_PI*f*(t*256+i)/fs);
                in[i*2+1]=0;
            }
            RCRender(0,NULL,&a,NULL,&b,NULL,filter);
            for(int i=0;i<256;i++) {
                assert(out[i*2+1]==0);
                if(t>=100){x+=in[i*2]*in[i*2];y+=out[i*2]*out[i*2];}
            }
        }
        double ideal=-10*log10(1+pow(tan(M_PI*fc/fs)/tan(M_PI*f/fs),2*order));
        assert(fabs(10*log10(y/x)-ideal)<0.06);
        assert(RCHealth(filter)==1);
        RCFree(filter); count++;
    }
    printf("OK: %d stereo filter responses, 44.1/48 kHz\n",count);
}
