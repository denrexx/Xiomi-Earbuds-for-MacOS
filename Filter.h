#pragma once
#include <CoreAudio/CoreAudio.h>
typedef struct RCFilter RCFilter;
RCFilter *RCNew(double sampleRate, int cutoff, int order);
void RCFree(RCFilter *s);
void RCSet(RCFilter *s, int cutoff, int order);
unsigned RCBlocks(RCFilter *s);
unsigned RCEmpty(RCFilter *s);
int RCHealth(RCFilter *s);
OSStatus RCRender(AudioDeviceID, const AudioTimeStamp *, const AudioBufferList *, const AudioTimeStamp *, AudioBufferList *, const AudioTimeStamp *, void *);
