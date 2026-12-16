#import "SMBAppDelegate.h"
#import "SMBViewController.h"

@implementation SMBAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  (void)application;
  (void)launchOptions;

  self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  self.viewController = [[SMBViewController alloc] init];
  self.window.rootViewController = self.viewController;
  [self.window makeKeyAndVisible];
  return YES;
}

- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
  sourceApplication:(NSString *)sourceApplication
         annotation:(id)annotation {
  (void)application;
  (void)sourceApplication;
  (void)annotation;

  if (!url || ![url isFileURL]) {
    return NO;
  }

  NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
  NSString *docsDir = paths.count > 0 ? [paths objectAtIndex:0] : NSTemporaryDirectory();
  NSString *destPath = [docsDir stringByAppendingPathComponent:[url lastPathComponent]];

  NSFileManager *fm = [NSFileManager defaultManager];
  [fm removeItemAtPath:destPath error:nil];
  if ([fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:destPath] error:nil]) {
    [self.viewController loadROMAtPath:destPath];
    return YES;
  }
  return NO;
}

@end
