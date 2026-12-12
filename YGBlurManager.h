//
//  YGBlurManager.h
//  DouyinBlur
//

#import <UIKit/UIKit.h>

@interface YGBlurManager : NSObject

+ (instancetype)shared;

/// 总开关
@property (nonatomic, assign) BOOL enabled;
/// 模糊半径（0 - 40，0 = 只压暗不模糊）
@property (nonatomic, assign) CGFloat radius;

/// 注册前后台通知（在 %ctor 里调一次）
- (void)installObservers;

/// 手动盖一层模糊（切后台走这条）
- (void)showBlurCover;
/// 移除模糊层
- (void)hideBlurCover;
/// 当前是否正在遮盖
- (BOOL)isCoverVisible;

/// 实时预览：抓一帧当前画面并盖住，仅用于拖动滑杆时看效果。
/// 预览层不接收触摸，滑杆照常拖；松手调 endPreview 撤掉。
- (void)beginPreview;
/// 用新的半径重糊缓存的那一帧（拖动中每次值变化都调，不会重新截图）。
- (void)updatePreviewRadius:(CGFloat)radius;
/// 结束预览。
- (void)endPreview;
- (BOOL)isPreviewing;

@end
