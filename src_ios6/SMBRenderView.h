#import <UIKit/UIKit.h>
#include <stdint.h>

@interface SMBRenderView : UIView

- (void)uploadRGBAFrame:(const uint8_t *)rgbaBytes;
- (void)clearToBlack;

@end
