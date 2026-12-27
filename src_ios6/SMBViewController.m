#import "SMBViewController.h"
#import "SMBRenderView.h"
#import "SMBAudioEngine.h"
#import "smb_ios_bridge.h"

#import <QuartzCore/QuartzCore.h>

// Fallback for systems without presentViewController:/dismissViewController: (pre-iOS 5).
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void SMBPresentVC(UIViewController *host, UIViewController *vc) {
  if ([host respondsToSelector:@selector(presentViewController:animated:completion:)]) {
    [host presentViewController:vc animated:YES completion:nil];
  } else {
    [host presentModalViewController:vc animated:YES];
  }
}
static void SMBDismissVC(UIViewController *host) {
  if ([host respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
    [host dismissViewControllerAnimated:YES completion:nil];
  } else {
    [host dismissModalViewControllerAnimated:YES];
  }
}
#pragma clang diagnostic pop
#include <math.h>

static void BridgeApuWrite(void *ctx, uint16_t addr, uint8_t data) {
  SMBAudioEngine *audio = (__bridge SMBAudioEngine *)ctx;
  [audio writeRegister:addr data:data];
}

static void BridgeApuEndFrame(void *ctx) {
  SMBAudioEngine *audio = (__bridge SMBAudioEngine *)ctx;
  [audio endFrame];
}

#pragma mark - Visual Analog Stick View (iOS 6 Compatible)

@interface SMBAnalogStickView : UIView
- (void)updateWithTouchPoint:(CGPoint)pointInParent active:(BOOL)active;
- (void)resetToCenter;
@end

@implementation SMBAnalogStickView {
  UIView *_knobView;
  BOOL _isActive;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.backgroundColor = [UIColor clearColor];
    self.opaque = NO;
    self.userInteractionEnabled = NO;

    _knobView = [[UIView alloc] initWithFrame:CGRectZero];
    _knobView.backgroundColor = [UIColor colorWithWhite:0.32f alpha:0.92f];
    _knobView.layer.borderWidth = 2.0f;
    _knobView.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.45f].CGColor;
    _knobView.userInteractionEnabled = NO;
    [self addSubview:_knobView];
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat size = MIN(self.bounds.size.width, self.bounds.size.height);
  CGFloat knobSize = floorf(size * 0.44f);
  if (!_isActive) {
    _knobView.frame = CGRectMake((self.bounds.size.width - knobSize) * 0.5f,
                                 (self.bounds.size.height - knobSize) * 0.5f,
                                 knobSize,
                                 knobSize);
  }
  _knobView.layer.cornerRadius = knobSize * 0.5f;
  [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
  CGContextRef ctx = UIGraphicsGetCurrentContext();
  if (!ctx) return;

  CGFloat size = MIN(rect.size.width, rect.size.height);
  CGRect circleRect = CGRectMake((rect.size.width - size) * 0.5f + 2.0f,
                                 (rect.size.height - size) * 0.5f + 2.0f,
                                 size - 4.0f,
                                 size - 4.0f);

  // Outer analog socket
  CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:0.14f alpha:0.74f].CGColor);
  CGContextFillEllipseInRect(ctx, circleRect);

  CGContextSetLineWidth(ctx, 1.5f);
  CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0f alpha:(_isActive ? 0.42f : 0.24f)].CGColor);
  CGContextStrokeEllipseInRect(ctx, circleRect);

  // Inner deadzone ring & subtle axis guides
  CGFloat cx = CGRectGetMidX(circleRect);
  CGFloat cy = CGRectGetMidY(circleRect);
  CGFloat dzRadius = (size - 4.0f) * 0.16f;
  CGRect dzRect = CGRectMake(cx - dzRadius, cy - dzRadius, dzRadius * 2.0f, dzRadius * 2.0f);
  CGContextSetLineWidth(ctx, 1.0f);
  CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0f alpha:0.12f].CGColor);
  CGContextStrokeEllipseInRect(ctx, dzRect);

  CGFloat r = (size - 4.0f) * 0.44f;
  CGContextMoveToPoint(ctx, cx - r, cy);
  CGContextAddLineToPoint(ctx, cx + r, cy);
  CGContextMoveToPoint(ctx, cx, cy - r);
  CGContextAddLineToPoint(ctx, cx, cy + r);
  CGContextStrokePath(ctx);
}

- (void)updateWithTouchPoint:(CGPoint)pointInParent active:(BOOL)active {
  if (!active) {
    [self resetToCenter];
    return;
  }

  if (!_isActive) {
    _isActive = YES;
    _knobView.backgroundColor = [UIColor colorWithWhite:0.46f alpha:0.96f];
    [self setNeedsDisplay];
  }

  CGFloat cx = CGRectGetMidX(self.frame);
  CGFloat cy = CGRectGetMidY(self.frame);
  CGFloat dx = pointInParent.x - cx;
  CGFloat dy = pointInParent.y - cy;

  CGFloat baseSize = MIN(self.bounds.size.width, self.bounds.size.height);
  CGFloat knobSize = _knobView.bounds.size.width;
  CGFloat maxTravel = MAX(1.0f, (baseSize - knobSize) * 0.5f - 2.0f);
  CGFloat dist = hypotf(dx, dy);
  if (dist > maxTravel && dist > 0.001f) {
    float scale = (float)(maxTravel / dist);
    dx *= scale;
    dy *= scale;
  }

  _knobView.center = CGPointMake(self.bounds.size.width * 0.5f + dx,
                                 self.bounds.size.height * 0.5f + dy);
}

- (void)resetToCenter {
  if (_isActive) {
    _isActive = NO;
    _knobView.backgroundColor = [UIColor colorWithWhite:0.32f alpha:0.92f];
    [self setNeedsDisplay];
  }
  _knobView.center = CGPointMake(self.bounds.size.width * 0.5f,
                                 self.bounds.size.height * 0.5f);
}

@end

@interface SMBRomPickerController : UITableViewController
@property (nonatomic, copy) NSArray *romFiles;
@property (nonatomic, copy) NSString *documentsDir;
@property (nonatomic, copy) void (^onSelectROM)(NSString *fullPath);
@property (nonatomic, copy) void (^onCancel)(void);
@end

@implementation SMBRomPickerController

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"ROM Library";
  self.navigationItem.rightBarButtonItem =
      [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                    target:self
                                                    action:@selector(dismissSelf)];
  [self reloadRomList];
}

- (void)dismissSelf {
  if (self.onCancel) {
    self.onCancel();
  }
  SMBDismissVC(self);
}

- (void)reloadRomList {
  NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
  self.documentsDir = paths.count > 0 ? [paths objectAtIndex:0] : @"";
  NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.documentsDir error:nil];
  NSMutableArray *filtered = [NSMutableArray array];
  for (NSString *name in contents) {
    NSString *ext = [[name pathExtension] lowercaseString];
    if ([ext isEqualToString:@"nes"] || [ext isEqualToString:@"fds"]) {
      [filtered addObject:name];
    }
  }
  self.romFiles = [filtered sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
  [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return self.romFiles.count > 0 ? (NSInteger)self.romFiles.count : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  static NSString *kCellId = @"RomCell";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellId];
  if (!cell) {
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:kCellId];
  }
  if (self.romFiles.count == 0) {
    cell.textLabel.text = @"No .nes or .fds ROMs found";
    cell.detailTextLabel.text = @"Copy ROM via iTunes File Sharing or Open In";
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
  } else {
    NSString *filename = [self.romFiles objectAtIndex:(NSUInteger)indexPath.row];
    cell.textLabel.text = filename;
    cell.detailTextLabel.text = @"Super Mario Bros. / Lost Levels ROM";
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
  }
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (self.romFiles.count == 0) return;
  NSString *filename = [self.romFiles objectAtIndex:(NSUInteger)indexPath.row];
  NSString *fullPath = [self.documentsDir stringByAppendingPathComponent:filename];
  if (self.onSelectROM) {
    self.onSelectROM(fullPath);
  }
  SMBDismissVC(self);
}

@end

#pragma mark - Level picker (SMB1)

@interface SMBLevelPickerController : UITableViewController
@property (nonatomic, assign) NSInteger currentWorld;
@property (nonatomic, assign) NSInteger currentLevel;
@property (nonatomic, copy) void (^onSelectLevel)(NSInteger world, NSInteger level);
@property (nonatomic, copy) void (^onCancel)(void);
@end

@implementation SMBLevelPickerController

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Select Level";
  self.navigationItem.rightBarButtonItem =
      [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                    target:self
                                                    action:@selector(dismissSelf)];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  NSInteger w = MAX(1, MIN(8, self.currentWorld));
  NSInteger l = MAX(1, MIN(4, self.currentLevel));
  [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:(l - 1) inSection:(w - 1)]
                        atScrollPosition:UITableViewScrollPositionMiddle
                                animated:NO];
}

- (void)dismissSelf {
  if (self.onCancel) {
    self.onCancel();
  }
  SMBDismissVC(self);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return 8;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  return [NSString stringWithFormat:@"World %d", (int)section + 1];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  static NSString *kCellId = @"LevelCell";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellId];
  if (!cell) {
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:kCellId];
  }
  NSInteger world = indexPath.section + 1;
  NSInteger level = indexPath.row + 1;
  cell.textLabel.text = [NSString stringWithFormat:@"%d-%d%@", (int)world, (int)level,
                         (level == 4) ? @"  (Castle)" : @""];
  cell.accessoryType = (world == self.currentWorld && level == self.currentLevel)
                           ? UITableViewCellAccessoryCheckmark
                           : UITableViewCellAccessoryNone;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (self.onSelectLevel) {
    self.onSelectLevel(indexPath.section + 1, indexPath.row + 1);
  }
  SMBDismissVC(self);
}

@end

@implementation SMBViewController {
  SMBRenderView *_renderView;
  SMBAudioEngine *_audioEngine;
  SMBiOSContext *_smbCtx;
  CADisplayLink *_displayLink;

  NSString *_currentROMPath;
  BOOL _paused;

  // Virtual controller views
  UIView *_toolbar;
  UIButton *_romsBtn;
  UIButton *_resetBtn;
  UIButton *_muteBtn;
  UIButton *_levelBtn;
  UILabel *_statusLabel;

  NSInteger _startWorld; // SMB1 start level, 1-8 / 1-4
  NSInteger _startLevel;

  SMBAnalogStickView *_analogStick;
  UIView *_btnA;
  UIView *_btnB;
  UIView *_btnSelect;
  UIView *_btnStart;

  NSMutableDictionary *_activeTouches;
  NSValue *_stickTouchKey;
  uint8_t _buttonMask;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.08f green:0.08f blue:0.10f alpha:1.0f];
  self.view.multipleTouchEnabled = YES;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  if ([self respondsToSelector:@selector(setWantsFullScreenLayout:)]) {
    self.wantsFullScreenLayout = YES;
  }
#pragma clang diagnostic pop

  _activeTouches = [[NSMutableDictionary alloc] init];
  _audioEngine = [[SMBAudioEngine alloc] initWithSampleRate:44100.0];
  [_audioEngine start];

  _renderView = [[SMBRenderView alloc] initWithFrame:CGRectZero];
  _renderView.userInteractionEnabled = NO;
  [self.view addSubview:_renderView];

  [self buildControls];
  [self layoutControlsForSize:self.view.bounds.size];

  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(appDidResignActive)
                                               name:UIApplicationWillResignActiveNotification
                                             object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(appDidBecomeActive)
                                               name:UIApplicationDidBecomeActiveNotification
                                             object:nil];

  [self tryLoadDefaultROM];
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [_displayLink invalidate];
  [_audioEngine stop];
  if (_smbCtx) {
    smb_ios_destroy(_smbCtx);
    _smbCtx = NULL;
  }
}

- (UIView *)makePadButtonWithTitle:(NSString *)title bgColor:(UIColor *)bg radius:(CGFloat)radius fontSize:(CGFloat)fontSize {
  UIView *v = [[UIView alloc] initWithFrame:CGRectZero];
  v.backgroundColor = bg;
  v.layer.cornerRadius = radius;
  v.layer.borderWidth = 1.5f;
  v.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.30f].CGColor;
  v.userInteractionEnabled = NO;

  UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
  lbl.text = title;
  lbl.textColor = [UIColor whiteColor];
  lbl.font = [UIFont boldSystemFontOfSize:fontSize];
  lbl.textAlignment = NSTextAlignmentCenter;
  lbl.backgroundColor = [UIColor clearColor];
  lbl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [v addSubview:lbl];
  return v;
}

- (UIButton *)makeToolbarButton:(NSString *)title action:(SEL)sel {
  UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
  [btn setTitle:title forState:UIControlStateNormal];
  [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  btn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0f];
  btn.backgroundColor = [UIColor colorWithWhite:0.20f alpha:0.85f];
  btn.layer.cornerRadius = 5.0f;
  [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
  return btn;
}

- (void)buildControls {
  NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
  _startWorld = [defs integerForKey:@"smb.startWorld"];
  _startLevel = [defs integerForKey:@"smb.startLevel"];
  if (_startWorld < 1 || _startWorld > 8) _startWorld = 1;
  if (_startLevel < 1 || _startLevel > 4) _startLevel = 1;

  _toolbar = [[UIView alloc] initWithFrame:CGRectZero];
  _toolbar.backgroundColor = [UIColor colorWithWhite:0.05f alpha:0.75f];
  [self.view addSubview:_toolbar];

  _romsBtn = [self makeToolbarButton:@"ROMs" action:@selector(openROMPicker)];
  _resetBtn = [self makeToolbarButton:@"Reset" action:@selector(resetGame)];
  _muteBtn = [self makeToolbarButton:@"Sound: On" action:@selector(toggleMute)];
  _levelBtn = [self makeToolbarButton:@"Lv 1-1" action:@selector(openLevelPicker)];
  _levelBtn.hidden = YES; // shown only when an SMB1 ROM is loaded

  _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
  _statusLabel.text = @"Tap ROMs to load SMB1 / SMB2J";
  _statusLabel.textColor = [UIColor colorWithWhite:0.78f alpha:1.0f];
  _statusLabel.font = [UIFont systemFontOfSize:11.0f];
  _statusLabel.backgroundColor = [UIColor clearColor];
  _statusLabel.textAlignment = NSTextAlignmentRight;

  [_toolbar addSubview:_romsBtn];
  [_toolbar addSubview:_resetBtn];
  [_toolbar addSubview:_muteBtn];
  [_toolbar addSubview:_levelBtn];
  [_toolbar addSubview:_statusLabel];

  _analogStick = [[SMBAnalogStickView alloc] initWithFrame:CGRectZero];

  _btnB = [self makePadButtonWithTitle:@"B"
                               bgColor:[UIColor colorWithRed:0.78f green:0.16f blue:0.18f alpha:0.84f]
                                radius:30.0f
                              fontSize:18.0f];
  _btnA = [self makePadButtonWithTitle:@"A"
                               bgColor:[UIColor colorWithRed:0.78f green:0.16f blue:0.18f alpha:0.84f]
                                radius:30.0f
                              fontSize:18.0f];
  _btnSelect = [self makePadButtonWithTitle:@"SELECT"
                                    bgColor:[UIColor colorWithWhite:0.24f alpha:0.82f]
                                     radius:8.0f
                                   fontSize:14.0f];
  _btnStart = [self makePadButtonWithTitle:@"START"
                                   bgColor:[UIColor colorWithWhite:0.24f alpha:0.82f]
                                    radius:8.0f
                                  fontSize:14.0f];

  [self.view addSubview:_analogStick];
  [self.view addSubview:_btnB];
  [self.view addSubview:_btnA];
  [self.view addSubview:_btnSelect];
  [self.view addSubview:_btnStart];
}

- (void)viewWillLayoutSubviews {
  [super viewWillLayoutSubviews];
  [self layoutControlsForSize:self.view.bounds.size];
}

- (void)layoutControlsForSize:(CGSize)size {
  CGFloat w = size.width;
  CGFloat h = size.height;
  BOOL isLandscape = (w > h);
  CGFloat barH = 34.0f;

  _toolbar.frame = CGRectMake(0, 0, w, barH);
  _romsBtn.frame = CGRectMake(6, 4, 50, 26);
  _resetBtn.frame = CGRectMake(60, 4, 50, 26);
  _muteBtn.frame = CGRectMake(114, 4, 74, 26);
  _levelBtn.frame = CGRectMake(192, 4, 54, 26);
  _statusLabel.frame = CGRectMake(250, 4, MAX(0.0f, w - 256.0f), 26);

  if (isLandscape) {
    _renderView.frame = CGRectMake(0, barH, w, h - barH);

    // The game is aspect-fit and centered, so the left/right strips are free.
    // Keep every control inside those strips so nothing covers the picture.
    CGFloat gameW = MIN(w, (h - barH) * (256.0f / 240.0f));
    CGFloat margin = floorf((w - gameW) * 0.5f);

    CGFloat stickSize = MAX(100.0f, MIN(MIN(144.0f, h * 0.44f), margin - 8.0f));
    CGFloat stickX = MAX(8.0f, floorf((margin - stickSize) * 0.5f));
    CGFloat stickY = h - stickSize - 16.0f;
    _analogStick.frame = CGRectMake(stickX, stickY, stickSize, stickSize);

    CGFloat abSize = MAX(48.0f, MIN(64.0f, floorf((margin - 24.0f) * 0.5f)));
    _btnB.frame = CGRectMake(w - abSize * 2 - 18.0f, h - abSize - 16.0f, abSize, abSize);
    _btnA.frame = CGRectMake(w - abSize - 8.0f, h - abSize - 16.0f - abSize * 0.6f, abSize, abSize);
    _btnB.layer.cornerRadius = abSize * 0.5f;
    _btnA.layer.cornerRadius = abSize * 0.5f;

    // SELECT above the stick (left strip), START above A/B (right strip).
    CGFloat btnW = MIN(96.0f, MAX(70.0f, margin - 12.0f));
    CGFloat btnH = 34.0f;
    CGFloat rowY = MAX(barH + 8.0f, stickY - btnH - 12.0f);
    _btnSelect.frame = CGRectMake(MAX(6.0f, floorf((margin - btnW) * 0.5f)), rowY, btnW, btnH);
    _btnStart.frame = CGRectMake(w - margin + MAX(0.0f, floorf((margin - btnW) * 0.5f)), rowY, btnW, btnH);
  } else {
    CGFloat screenH = floorf(w * (240.0f / 256.0f));
    if (barH + screenH > h - 180.0f) {
      screenH = h - barH - 180.0f;
    }
    _renderView.frame = CGRectMake(0, barH, w, screenH);

    CGFloat deckTop = barH + screenH;
    CGFloat deckH = h - deckTop;

    // Reserve a 52pt row at the bottom for SELECT/START so they never overlap the stick.
    CGFloat stickSize = MIN(132.0f, deckH - 66.0f);
    _analogStick.frame = CGRectMake(18.0f, deckTop + 10.0f, stickSize, stickSize);

    CGFloat abSize = 60.0f;
    _btnB.frame = CGRectMake(w - abSize * 2 - 30.0f, deckTop + 54.0f, abSize, abSize);
    _btnA.frame = CGRectMake(w - abSize - 18.0f, deckTop + 32.0f, abSize, abSize);
    _btnB.layer.cornerRadius = abSize * 0.5f;
    _btnA.layer.cornerRadius = abSize * 0.5f;

    _btnSelect.frame = CGRectMake(w * 0.5f - 106.0f, h - 52.0f, 96.0f, 38.0f);
    _btnStart.frame = CGRectMake(w * 0.5f + 10.0f, h - 52.0f, 96.0f, 38.0f);
  }
}

#pragma mark - iOS 6 Rotation & Status Bar Compatibility

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
  return orientation != UIInterfaceOrientationPortraitUpsideDown;
}
#pragma clang diagnostic pop

- (BOOL)shouldAutorotate {
  return YES;
}

- (NSUInteger)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (BOOL)prefersStatusBarHidden {
  return YES;
}

#pragma mark - ROM Management & Loop

- (NSString *)documentsDirectory {
  NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
  return paths.count > 0 ? [paths objectAtIndex:0] : NSTemporaryDirectory();
}

- (void)tryLoadDefaultROM {
  NSString *docs = [self documentsDirectory];
  NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:docs error:nil];
  for (NSString *name in contents) {
    NSString *ext = [[name pathExtension] lowercaseString];
    if ([ext isEqualToString:@"nes"] || [ext isEqualToString:@"fds"]) {
      [self loadROMAtPath:[docs stringByAppendingPathComponent:name]];
      return;
    }
  }
  [_renderView clearToBlack];
}

- (void)loadROMAtPath:(NSString *)romPath {
  [_displayLink invalidate];
  _displayLink = nil;

  if (_smbCtx) {
    smb_ios_destroy(_smbCtx);
    _smbCtx = NULL;
  }

  const char *errStr = NULL;
  NSString *docs = [self documentsDirectory];
  _smbCtx = smb_ios_create([romPath fileSystemRepresentation],
                           [docs fileSystemRepresentation],
                           BridgeApuWrite,
                           BridgeApuEndFrame,
                           (__bridge void *)_audioEngine,
                           &errStr);

  [self updateLevelButton];
  if (!_smbCtx) {
    NSString *msg = errStr ? [NSString stringWithUTF8String:errStr] : @"Invalid ROM image";
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"ROM Error"
                                                    message:msg
                                                   delegate:nil
                                          cancelButtonTitle:@"OK"
                                          otherButtonTitles:nil];
    [alert show];
    _statusLabel.text = @"ROM load failed";
    return;
  }

  _currentROMPath = [romPath copy];
  _statusLabel.text = [romPath lastPathComponent];
  if (smb_ios_supports_level_select(_smbCtx)) {
    smb_ios_set_start_level(_smbCtx, (int)_startWorld, (int)_startLevel);
  }
  [self updateLevelButton];
  _paused = NO;

  _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(stepFrame)];
  _displayLink.frameInterval = 1; // 60Hz on iOS 6
  [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stepFrame {
  if (_paused || !_smbCtx) return;

  if (smb_ios_tick(_smbCtx, _buttonMask)) {
    const uint8_t *rgba = smb_ios_get_rgba_frame(_smbCtx);
    [_renderView uploadRGBAFrame:rgba];
  }
}

- (void)openROMPicker {
  _paused = YES;
  SMBRomPickerController *picker = [[SMBRomPickerController alloc] initWithStyle:UITableViewStylePlain];
  __unsafe_unretained SMBViewController *weakSelf = self;
  picker.onSelectROM = ^(NSString *fullPath) {
    [weakSelf loadROMAtPath:fullPath];
  };
  picker.onCancel = ^{
    [weakSelf appDidBecomeActive];
  };
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
  SMBPresentVC(self, nav);
}

- (void)updateLevelButton {
  BOOL supported = (_smbCtx && smb_ios_supports_level_select(_smbCtx));
  _levelBtn.hidden = !supported;
  [_levelBtn setTitle:[NSString stringWithFormat:@"Lv %d-%d", (int)_startWorld, (int)_startLevel]
             forState:UIControlStateNormal];
}

- (void)openLevelPicker {
  if (!_smbCtx || !smb_ios_supports_level_select(_smbCtx)) return;
  _paused = YES;
  SMBLevelPickerController *picker = [[SMBLevelPickerController alloc] initWithStyle:UITableViewStyleGrouped];
  picker.currentWorld = _startWorld;
  picker.currentLevel = _startLevel;
  __unsafe_unretained SMBViewController *weakSelf = self;
  picker.onSelectLevel = ^(NSInteger world, NSInteger level) {
    [weakSelf startAtWorld:world level:level];
  };
  picker.onCancel = ^{
    [weakSelf appDidBecomeActive];
  };
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
  SMBPresentVC(self, nav);
}

- (void)startAtWorld:(NSInteger)world level:(NSInteger)level {
  _startWorld = world;
  _startLevel = level;
  NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
  [defs setInteger:_startWorld forKey:@"smb.startWorld"];
  [defs setInteger:_startLevel forKey:@"smb.startLevel"];
  [defs synchronize];
  if (_currentROMPath) {
    [self loadROMAtPath:_currentROMPath]; // restarts the game; the new level is applied on load
  }
}

- (void)resetGame {
  if (_currentROMPath) {
    [self loadROMAtPath:_currentROMPath];
  }
}

- (void)toggleMute {
  BOOL nextMuted = !_audioEngine.muted;
  _audioEngine.muted = nextMuted;
  [_muteBtn setTitle:(nextMuted ? @"Sound: Off" : @"Sound: On") forState:UIControlStateNormal];
}

- (void)appDidResignActive {
  _paused = YES;
  [_audioEngine stop];
}

- (void)appDidBecomeActive {
  _paused = NO;
  [_audioEngine start];
}

#pragma mark - Multi-Touch Virtual Controller

- (BOOL)point:(CGPoint)pt insideCircleView:(UIView *)view padding:(CGFloat)pad {
  CGFloat cx = CGRectGetMidX(view.frame);
  CGFloat cy = CGRectGetMidY(view.frame);
  CGFloat r = MIN(view.bounds.size.width, view.bounds.size.height) * 0.5f + pad;
  return hypotf(pt.x - cx, pt.y - cy) <= r;
}

- (void)recomputeButtons {
  uint8_t mask = 0;
  BOOL stickActive = NO;
  CGPoint stickPoint = CGPointZero;

  if (_stickTouchKey) {
    NSValue *stickVal = [_activeTouches objectForKey:_stickTouchKey];
    if (stickVal) {
      stickActive = YES;
      stickPoint = [stickVal CGPointValue];
    } else {
      _stickTouchKey = nil;
    }
  }

  for (NSValue *key in _activeTouches) {
    CGPoint pt = [[_activeTouches objectForKey:key] CGPointValue];

    if (!stickActive && [self point:pt insideCircleView:_analogStick padding:18.0f]) {
      _stickTouchKey = key;
      stickActive = YES;
      stickPoint = pt;
    }

    if (![_stickTouchKey isEqual:key]) {
      if ([self point:pt insideCircleView:_btnA padding:10.0f]) {
        mask |= SMB_BTN_A;
      }
      if ([self point:pt insideCircleView:_btnB padding:10.0f]) {
        mask |= SMB_BTN_B;
      }
      if (CGRectContainsPoint(CGRectInset(_btnSelect.frame, -10.0f, -10.0f), pt)) {
        mask |= SMB_BTN_SELECT;
      }
      if (CGRectContainsPoint(CGRectInset(_btnStart.frame, -10.0f, -10.0f), pt)) {
        mask |= SMB_BTN_START;
      }
    }
  }

  if (stickActive) {
    [_analogStick updateWithTouchPoint:stickPoint active:YES];
    CGFloat cx = CGRectGetMidX(_analogStick.frame);
    CGFloat cy = CGRectGetMidY(_analogStick.frame);
    CGFloat dx = stickPoint.x - cx;
    CGFloat dy = stickPoint.y - cy;
    CGFloat deadzone = _analogStick.bounds.size.width * 0.16f;
    if (dx < -deadzone) mask |= SMB_BTN_LEFT;
    if (dx >  deadzone) mask |= SMB_BTN_RIGHT;
    if (dy < -deadzone) mask |= SMB_BTN_UP;
    if (dy >  deadzone) mask |= SMB_BTN_DOWN;
  } else {
    [_analogStick resetToCenter];
  }

  _btnA.backgroundColor = (mask & SMB_BTN_A)
      ? [UIColor colorWithRed:0.95f green:0.25f blue:0.27f alpha:0.95f]
      : [UIColor colorWithRed:0.78f green:0.16f blue:0.18f alpha:0.84f];
  _btnB.backgroundColor = (mask & SMB_BTN_B)
      ? [UIColor colorWithRed:0.95f green:0.25f blue:0.27f alpha:0.95f]
      : [UIColor colorWithRed:0.78f green:0.16f blue:0.18f alpha:0.84f];
  _btnSelect.backgroundColor = (mask & SMB_BTN_SELECT)
      ? [UIColor colorWithWhite:0.42f alpha:0.95f]
      : [UIColor colorWithWhite:0.24f alpha:0.82f];
  _btnStart.backgroundColor = (mask & SMB_BTN_START)
      ? [UIColor colorWithWhite:0.42f alpha:0.95f]
      : [UIColor colorWithWhite:0.24f alpha:0.82f];

  _buttonMask = mask;
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
  (void)event;
  for (UITouch *t in touches) {
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)t];
    CGPoint pt = [t locationInView:self.view];
    [_activeTouches setObject:[NSValue valueWithCGPoint:pt] forKey:key];
    if (!_stickTouchKey && [self point:pt insideCircleView:_analogStick padding:18.0f]) {
      _stickTouchKey = key;
    }
  }
  [self recomputeButtons];
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
  (void)event;
  for (UITouch *t in touches) {
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)t];
    CGPoint pt = [t locationInView:self.view];
    [_activeTouches setObject:[NSValue valueWithCGPoint:pt] forKey:key];
  }
  [self recomputeButtons];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
  (void)event;
  for (UITouch *t in touches) {
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)t];
    [_activeTouches removeObjectForKey:key];
    if ([_stickTouchKey isEqual:key]) {
      _stickTouchKey = nil;
    }
  }
  [self recomputeButtons];
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
  [self touchesEnded:touches withEvent:event];
}

@end
