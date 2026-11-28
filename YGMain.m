//
//  YGMain.m
//  DouyinBlur
//
//  入口。三个约束：
//    1. 不依赖 Logos / substrate —— 纯 runtime 打点，TrollFools 注入也零依赖
//    2. 不用 __attribute__((constructor)) 当唯一入口 ——
//       clang/lld 会把构造函数放进 __TEXT,__init_offsets，
//       部分 dyld 只认 __DATA,__mod_init_func，会静默不执行
//    3. 所以主入口是 ObjC +load：只要镜像被加载，runtime 一定调它
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "YGBlurManager.h"
#import "YGSettingsInjector.h"

static BOOL YGInstalled = NO;
static IMP YGOrigLayoutSubviews = NULL;

static void YGLayoutSubviewsHook(UITableView *self, SEL _cmd) {
    if (YGOrigLayoutSubviews) {
        ((void (*)(id, SEL))YGOrigLayoutSubviews)(self, _cmd);
    }
    [[YGSettingsInjector shared] inspectTableView:self];
}

static void YGInstall(void) {
    if (YGInstalled) return;
    YGInstalled = YES;

    // 1) 表格布局时嗅探抖音设置页
    Class tableViewClass = objc_getClass("UITableView");
    if (tableViewClass) {
        SEL sel = @selector(layoutSubviews);
        Method method = class_getInstanceMethod(tableViewClass, sel);
        if (method) {
            YGOrigLayoutSubviews = method_setImplementation(method, (IMP)YGLayoutSubviewsHook);
        }
    }

    // 2) 前后台通知
    [[YGBlurManager shared] installObservers];

    NSLog(@"[DouyinBlur] installed. enabled=%@ radius=%.0f",
          [YGBlurManager shared].enabled ? @"YES" : @"NO",
          [YGBlurManager shared].radius);
}

#pragma mark - 主入口：+load

@interface YGBootstrap : NSObject
@end

@implementation YGBootstrap

+ (void)load {
    @autoreleasepool {
        YGInstall();
    }
}

@end

#pragma mark - 兜底：构造函数（万一 +load 没生效）

__attribute__((constructor))
static void YGConstructor(void) {
    @autoreleasepool {
        YGInstall();
    }
}
