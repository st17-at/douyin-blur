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

/// 手动盖一层模糊（也可用于"预览"）
- (void)showBlurCover;
/// 移除模糊层
- (void)hideBlurCover;
/// 当前是否正在遮盖
- (BOOL)isCoverVisible;

@end
