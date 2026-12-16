#import <Foundation/Foundation.h>
#include <stdint.h>

@interface SMBAudioEngine : NSObject

@property (nonatomic, assign, getter=isMuted) BOOL muted;

- (instancetype)initWithSampleRate:(double)sampleRate;
- (BOOL)start;
- (void)stop;
- (void)writeRegister:(uint16_t)addr data:(uint8_t)data;
- (void)endFrame;

@end
