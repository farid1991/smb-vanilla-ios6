#import "SMBAudioEngine.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

#include "nes_apu/Nes_Apu.h"
#ifdef USE_FDS_AUDIO
#include "nes_apu/Nes_Fds_Apu.h"
#endif

#include <libkern/OSAtomic.h>
#include <stdint.h>
#include <string.h>
#include <type_traits>

static_assert(std::is_same<blip_sample_t, int16_t>::value,
              "blip_sample_t must be int16_t");

static const uint32_t kRingBufferCapacity = 8192; // power of 2 (~185ms at 44.1kHz)

static const uint32_t kPrimeSamples = 1024; // ~23ms cushion before playback starts

struct SMBRingBuffer {
  int16_t samples[kRingBufferCapacity];
  volatile uint32_t writeIndex;
  volatile uint32_t readIndex;
  volatile uint32_t primed; // touched only by the render callback
};

static inline uint32_t RingAvailableToRead(const SMBRingBuffer *rb) {
  return (rb->writeIndex - rb->readIndex) & (kRingBufferCapacity - 1);
}

static inline uint32_t RingAvailableToWrite(const SMBRingBuffer *rb) {
  return (kRingBufferCapacity - 1) - RingAvailableToRead(rb);
}

static void RingWrite(SMBRingBuffer *rb, const int16_t *src, uint32_t count) {
  uint32_t avail = RingAvailableToWrite(rb);
  if (count > avail) {
    count = avail;
  }
  uint32_t w = rb->writeIndex;
  for (uint32_t i = 0; i < count; i++) {
    rb->samples[(w + i) & (kRingBufferCapacity - 1)] = src[i];
  }
  OSMemoryBarrier();
  rb->writeIndex = (w + count) & (kRingBufferCapacity - 1);
}

static uint32_t RingRead(SMBRingBuffer *rb, int16_t *dst, uint32_t count) {
  uint32_t avail = RingAvailableToRead(rb);
  if (!rb->primed) {
    if (avail < kPrimeSamples) {
      memset(dst, 0, count * sizeof(int16_t));
      return 0;
    }
    rb->primed = 1;
  }
  if (avail < count) {
    rb->primed = 0; // underrun: rebuild the cushion instead of stuttering
  }
  uint32_t toRead = count < avail ? count : avail;
  uint32_t r = rb->readIndex;
  for (uint32_t i = 0; i < toRead; i++) {
    dst[i] = rb->samples[(r + i) & (kRingBufferCapacity - 1)];
  }
  OSMemoryBarrier();
  rb->readIndex = (r + toRead) & (kRingBufferCapacity - 1);
  if (toRead < count) {
    memset(dst + toRead, 0, (count - toRead) * sizeof(int16_t));
  }
  return toRead;
}

static OSStatus RemoteIORenderCallback(
    void *inRefCon,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) {
  (void)ioActionFlags;
  (void)inTimeStamp;
  (void)inBusNumber;

  SMBRingBuffer *rb = (SMBRingBuffer *)inRefCon;
  if (!ioData || ioData->mNumberBuffers < 1) {
    return noErr;
  }

  int16_t *outBuf = (int16_t *)ioData->mBuffers[0].mData;
  if (outBuf && inNumberFrames > 0) {
    RingRead(rb, outBuf, inNumberFrames);
  }
  return noErr;
}

@implementation SMBAudioEngine {
  double _sampleRate;
  Blip_Buffer *_blipBuf;
  Nes_Apu *_apu;
#ifdef USE_FDS_AUDIO
  Nes_Fds_Apu *_fdsApu;
#endif
  blip_time_t _clock;
  int _frameToggle;
  int16_t _tempBuf[2048];
  SMBRingBuffer _ring;
  AudioUnit _audioUnit;
  BOOL _running;
  BOOL _initialized;
}

static int NullDmcReader(int unused) {
  (void)unused;
  return 0x55;
}

- (instancetype)initWithSampleRate:(double)sampleRate {
  self = [super init];
  if (self) {
    _sampleRate = sampleRate > 0 ? sampleRate : 44100.0;
    memset(&_ring, 0, sizeof(_ring));

    _blipBuf = new Blip_Buffer();
    _apu = new Nes_Apu();
#ifdef USE_FDS_AUDIO
    _fdsApu = new Nes_Fds_Apu();
#endif

    _blipBuf->clock_rate(1789773);
    if (_blipBuf->set_sample_rate((int)_sampleRate)) {
      _initialized = NO;
      return self;
    }

    _apu->dmc_reader = NullDmcReader;
    _apu->set_output(_blipBuf);
#ifdef USE_FDS_AUDIO
    _fdsApu->set_output(_blipBuf);
#endif
    _initialized = YES;

    // AVAudioSessionInterruptionNotification is iOS 6+ (weak-linked on older systems).
    if (&AVAudioSessionInterruptionNotification != NULL) {
      [[NSNotificationCenter defaultCenter] addObserver:self
                                               selector:@selector(handleAudioInterruption:)
                                                   name:AVAudioSessionInterruptionNotification
                                                 object:nil];
    }
  }
  return self;
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [self stop];
#ifdef USE_FDS_AUDIO
  delete _fdsApu;
#endif
  delete _apu;
  delete _blipBuf;
}

- (void)handleAudioInterruption:(NSNotification *)note {
  NSDictionary *info = note.userInfo;
  NSUInteger type = [[info objectForKey:AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
  if (type == AVAudioSessionInterruptionTypeBegan) {
    if (_running && _audioUnit) {
      AudioOutputUnitStop(_audioUnit);
    }
  } else if (type == AVAudioSessionInterruptionTypeEnded) {
    if (_running && _audioUnit) {
      [[AVAudioSession sharedInstance] setActive:YES error:nil];
      AudioOutputUnitStart(_audioUnit);
    }
  }
}

- (BOOL)start {
  if (!_initialized) return NO;
  if (_running) {
    // Re-kick the unit: on iOS < 6 there is no interruption notification, so a
    // phone call can leave it stopped while _running is still YES.
    if (_audioUnit) {
      [[AVAudioSession sharedInstance] setActive:YES error:nil];
      AudioOutputUnitStart(_audioUnit);
    }
    return YES;
  }

  NSError *sessionErr = nil;
  AVAudioSession *session = [AVAudioSession sharedInstance];
  [session setCategory:AVAudioSessionCategoryPlayback error:&sessionErr];
  if ([session respondsToSelector:@selector(setPreferredSampleRate:error:)]) {
    [session setPreferredSampleRate:_sampleRate error:&sessionErr];
  } else {
    [session setPreferredHardwareSampleRate:_sampleRate error:&sessionErr]; // iOS < 6
  }
  [session setPreferredIOBufferDuration:(512.0 / _sampleRate) error:&sessionErr];
  [session setActive:YES error:&sessionErr];

  AudioComponentDescription desc;
  memset(&desc, 0, sizeof(desc));
  desc.componentType = kAudioUnitType_Output;
  desc.componentSubType = kAudioUnitSubType_RemoteIO;
  desc.componentManufacturer = kAudioUnitManufacturer_Apple;

  AudioComponent comp = AudioComponentFindNext(NULL, &desc);
  if (!comp) return NO;

  if (AudioComponentInstanceNew(comp, &_audioUnit) != noErr) {
    return NO;
  }

  UInt32 enableOutput = 1;
  AudioUnitSetProperty(_audioUnit,
                       kAudioOutputUnitProperty_EnableIO,
                       kAudioUnitScope_Output,
                       0,
                       &enableOutput,
                       sizeof(enableOutput));

  AudioStreamBasicDescription format;
  memset(&format, 0, sizeof(format));
  format.mSampleRate = _sampleRate;
  format.mFormatID = kAudioFormatLinearPCM;
  format.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
  format.mFramesPerPacket = 1;
  format.mChannelsPerFrame = 1;
  format.mBitsPerChannel = 16;
  format.mBytesPerFrame = sizeof(int16_t);
  format.mBytesPerPacket = sizeof(int16_t);

  if (AudioUnitSetProperty(_audioUnit,
                           kAudioUnitProperty_StreamFormat,
                           kAudioUnitScope_Input,
                           0,
                           &format,
                           sizeof(format)) != noErr) {
    AudioComponentInstanceDispose(_audioUnit);
    _audioUnit = NULL;
    return NO;
  }

  AURenderCallbackStruct cb;
  cb.inputProc = RemoteIORenderCallback;
  cb.inputProcRefCon = &_ring;
  if (AudioUnitSetProperty(_audioUnit,
                           kAudioUnitProperty_SetRenderCallback,
                           kAudioUnitScope_Input,
                           0,
                           &cb,
                           sizeof(cb)) != noErr) {
    AudioComponentInstanceDispose(_audioUnit);
    _audioUnit = NULL;
    return NO;
  }

  if (AudioUnitInitialize(_audioUnit) != noErr) {
    AudioComponentInstanceDispose(_audioUnit);
    _audioUnit = NULL;
    return NO;
  }

  if (AudioOutputUnitStart(_audioUnit) != noErr) {
    AudioUnitUninitialize(_audioUnit);
    AudioComponentInstanceDispose(_audioUnit);
    _audioUnit = NULL;
    return NO;
  }

  _running = YES;
  return YES;
}

- (void)stop {
  if (_audioUnit) {
    AudioOutputUnitStop(_audioUnit);
    AudioUnitUninitialize(_audioUnit);
    AudioComponentInstanceDispose(_audioUnit);
    _audioUnit = NULL;
  }
  _running = NO;
}

- (void)writeRegister:(uint16_t)addr data:(uint8_t)data {
  if (!_initialized) return;
  _apu->write_register(_clock, addr, data);
#ifdef USE_FDS_AUDIO
  _fdsApu->write(_clock, addr, data);
#endif
  _clock += 4;
}

- (void)endFrame {
  if (!_initialized) return;
  _clock = 0;
  // Display link runs at 60.0Hz, not the NES's 60.0988Hz. 1789773/60 clocks per
  // frame yields exactly 735 samples at 44.1kHz, so the ring never drifts.
  (void)_frameToggle;
  blip_time_t frameLength = 29830;

  _apu->end_frame(frameLength);
#ifdef USE_FDS_AUDIO
  _fdsApu->end_frame(frameLength);
#endif
  _blipBuf->end_frame(frameLength);

  int count = _blipBuf->read_samples(_tempBuf, (long)(sizeof(_tempBuf) / sizeof(_tempBuf[0])));
  if (count > 0 && !_muted) {
    RingWrite(&_ring, _tempBuf, (uint32_t)count);
  }
}

@end
