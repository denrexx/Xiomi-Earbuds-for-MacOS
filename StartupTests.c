#include "Filter.h"
#include <assert.h>
#include <stdio.h>
int main(void){
    float in[1024]={.25f, .5f}, out[1024]={0};
    AudioBufferList a={1,{{2,sizeof(in),in}}}, b={1,{{2,sizeof(out),out}}};
    RCFilter *s=RCNew(48000,300,4);
    RCRender(0,NULL,NULL,NULL,&b,NULL,s);
    assert(RCHealth(s)==-3);
    b.mBuffers[0].mDataByteSize=128;
    RCRender(0,NULL,&a,NULL,&b,NULL,s);
    assert(RCHealth(s)==-5);
    b.mBuffers[0].mDataByteSize=sizeof(out);
    for(int i=0;i<500;i++) RCRender(0,NULL,&a,NULL,&b,NULL,s);
    assert(RCHealth(s)==1 && RCBlocks(s)==500 && RCEmpty(s)==2);
    RCFree(s); s=RCNew(48000,300,4);
    struct {UInt32 n; AudioBuffer buffers[3];} planar={3,{{1,sizeof(in)/2,in+512},{1,sizeof(in)/2,in},{1,sizeof(in)/2,in+512}}};
    RCRender(0,NULL,(AudioBufferList*)&planar,NULL,&b,NULL,s);
    assert(RCBlocks(s)==1 && out[0]>0 && out[1]==0);
    RCFree(s);
    puts("OK: empty buffer, short block, stereo recovery, planar with extra input");
}
