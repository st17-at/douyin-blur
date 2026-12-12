//
//  YGBlurManager.m
//  DouyinBlur
//
//  原理：
//  1. -applicationWillResignActive 时，iOS 还没抓 App Switcher 的缩略图；
//  2. 我们此刻把 keyWindow 截图 -> CIGaussianBlur(半径可调) -> 塞进一个 windowLevel 很高的顶层 UIWindow；
//  3. 系统随后抓到的缩略图里就是这张已经糊掉的脸，切到后台/多任务里看不穿。
//  4. -didBecomeActive 回来时移除，前台正常使用。
//

#import "YGBlurManager.h"
#import <CoreImage/CoreImage.h>

static NSString *const kYGDomain     = @"com.yg.douyinblur";
static NSString *const kYGKeyEnabled = @"enabled";
static NSString *const kYGKeyRadius  = @"radius";

@interface YGBlurManager ()
@property (nonatomic, strong) UIWindow *coverWindow;
@property (nonatomic, strong) UIImageView *coverImageView;
@property (nonatomic, strong) UIView *dimView;
/// 预览时缓存的那一帧原图：拖动滑杆只重糊它，不再重复截图。
@property (nonatomic, strong) UIImage *previewSnapshot;
@end

@implementation YGBlurManager

+ (instancetype)shared {
    static YGBlurManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[YGBlurManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        [[self defaults] registerDefaults:@{
            kYGKeyEnabled : @YES,
            kYGKeyRadius  : @12.0,
        }];
    }
    return self;
}

- (NSUserDefaults *)defaults {
    // 越狱环境下 App 与后续可能加的 Preferences 面板共用这个域
    return [[NSUserDefaults alloc] initWithSuiteName:kYGDomain];
}

#pragma mark - 配置

- (BOOL)enabled {
    return [[self defaults] boolForKey:kYGKeyEnabled];
}

- (void)setEnabled:(BOOL)enabled {
    NSUserDefaults *d = [self defaults];
    [d setBool:enabled forKey:kYGKeyEnabled];
    [d synchronize];
}

- (CGFloat)radius {
    return [[self defaults] doubleForKey:kYGKeyRadius];
}

- (void)setRadius:(CGFloat)radius {
    NSUserDefaults *d = [self defaults];
    [d setDouble:radius forKey:kYGKeyRadius];
    [d synchronize];
}

#pragma mark - 通知

- (void)installObservers {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserver:self
           selector:@selector(handleWillResignActive:)
               name:UIApplicationWillResignActiveNotification
             object:nil];

    [nc addObserver:self
           selector:@selector(handleDidEnterBackground:)
               name:UIApplicationDidEnterBackgroundNotification
             object:nil];

    [nc addObserver:self
           selector:@selector(handleWillEnterForeground:)
               name:UIApplicationWillEnterForegroundNotification
             object:nil];

    [nc addObserver:self
           selector:@selector(handleDidBecomeActive:)
               name:UIApplicationDidBecomeActiveNotification
             object:nil];
}

- (void)handleWillResignActive:(NSNotification *)note {
    [self showBlurCover];
}

- (void)handleDidEnterBackground:(NSNotification *)note {
    // 兜底：某些版本 willResignActive 到达时 window 还没就绪
    if (!self.coverWindow) {
        [self showBlurCover];
    }
}

- (void)handleWillEnterForeground:(NSNotification *)note {
    [self hideBlurCover];
}

- (void)handleDidBecomeActive:(NSNotification *)note {
    [self hideBlurCover];
}

#pragma mark - 遮盖层

- (BOOL)isCoverVisible {
    return self.coverWindow != nil;
}

- (void)showBlurCover {
    if (!self.enabled) return;
    if (self.coverWindow) return;

    UIWindow *target = [self keyWindow];
    if (!target) return;

    if (target.bounds.size.width < 1.0 || target.bounds.size.height < 1.0) return;

    UIImage *snapshot = [self snapshotOfWindow:target];
    if (!snapshot) return;

    [self presentCoverInWindow:target image:[self blurredImage:snapshot radius:self.radius] ?: snapshot];
}

/// 建遮盖层并铺图。window 只用来取尺寸，真正盖的是新窗口。
- (void)presentCoverInWindow:(UIWindow *)target image:(UIImage *)image {
    UIWindow *cover = [[UIWindow alloc] initWithFrame:target.bounds];
    cover.windowLevel = UIWindowLevelAlert + 1000;
    cover.backgroundColor = [UIColor blackColor];
    cover.opaque = YES;
    cover.userInteractionEnabled = NO;   // 只做视觉遮挡，不抢触摸

    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = [UIColor blackColor];
    cover.rootViewController = root;

    UIImageView *imageView = [[UIImageView alloc] initWithFrame:root.view.bounds];
    imageView.image = image;
    imageView.contentMode = UIViewContentModeScaleAspectFill;
    imageView.clipsToBounds = YES;
    imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root.view addSubview:imageView];

    UIView *dim = [[UIView alloc] initWithFrame:root.view.bounds];
    dim.backgroundColor = [UIColor blackColor];
    dim.alpha = 0.18;
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root.view addSubview:dim];

    cover.hidden = NO;

    self.coverWindow = cover;
    self.coverImageView = imageView;
    self.dimView = dim;
}

- (BOOL)isPreviewing {
    return self.previewSnapshot != nil;
}

- (void)beginPreview {
    if (self.coverWindow || self.previewSnapshot) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self beginPreview]; });
        return;
    }

    UIWindow *target = [self keyWindow];
    if (!target) return;
    UIImage *snapshot = [self snapshotOfWindow:target];
    if (!snapshot) return;

    self.previewSnapshot = snapshot;
    UIImage *blurred = [self blurredImage:snapshot radius:self.radius] ?: snapshot;
    [self presentCoverInWindow:target image:blurred];
}

- (void)updatePreviewRadius:(CGFloat)radius {
    if (!self.previewSnapshot || !self.coverImageView) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self updatePreviewRadius:radius]; });
        return;
    }
    UIImage *blurred = [self blurredImage:self.previewSnapshot radius:radius];
    if (blurred) self.coverImageView.image = blurred;
}

- (void)endPreview {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self endPreview]; });
        return;
    }
    self.previewSnapshot = nil;
    [self hideBlurCover];
}

- (void)hideBlurCover {
    if (!self.coverWindow) return;
    self.coverWindow.hidden = YES;
    self.coverWindow = nil;
    self.coverImageView = nil;
    self.dimView = nil;
}

#pragma mark - 截图 / 模糊

- (UIWindow *)keyWindow {
    UIApplication *app = UIApplication.sharedApplication;

    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState != UISceneActivationStateForegroundActive &&
                ws.activationState != UISceneActivationStateForegroundInactive) continue;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow && !w.hidden && w.alpha > 0.01) return w;
            }
        }
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindow *first = ((UIWindowScene *)scene).windows.firstObject;
            if (first) return first;
        }
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return app.keyWindow;
#pragma clang diagnostic pop
}

- (UIImage *)snapshotOfWindow:(UIWindow *)window {
    UIView *view = window.rootViewController.view ?: window;
    CGSize size = view.bounds.size;
    if (size.width < 1.0 || size.height < 1.0) return nil;

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = YES;
    format.scale = 1.0;   // 模糊本来就吃细节，1x 足够，快很多

    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];

    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        BOOL ok = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
        if (!ok) {
            // 视频/金属层偶尔画不出来，退到 layer 渲染
            [view.layer renderInContext:ctx.CGContext];
        }
    }];
}

- (UIImage *)blurredImage:(UIImage *)image radius:(CGFloat)radius {
    if (radius <= 0.1) return image;
    if (!image.CGImage) return image;

    CIImage *input = [CIImage imageWithCGImage:image.CGImage];
    if (!input) return image;

    CIFilter *filter = [CIFilter filterWithName:@"CIGaussianBlur"];
    if (!filter) return image;

    // 先 clamp 再模糊，否则四周会发黑
    [filter setValue:[input imageByClampingToExtent] forKey:kCIInputImageKey];
    [filter setValue:@(radius) forKey:kCIInputRadiusKey];

    CIImage *output = [filter.outputImage imageByCroppingToRect:input.extent];
    if (!output) return image;

    static CIContext *ciContext;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ciContext = [CIContext contextWithOptions:@{
            kCIContextUseSoftwareRenderer : @NO,
        }];
    });

    CGImageRef cgImage = [ciContext createCGImage:output fromRect:input.extent];
    if (!cgImage) return image;

    UIImage *result = [UIImage imageWithCGImage:cgImage
                                          scale:image.scale
                                    orientation:image.imageOrientation];
    CGImageRelease(cgImage);
    return result;
}

@end
