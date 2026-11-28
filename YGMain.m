//
//  YGMain.m
//  DouyinBlur
//
//  入口。不依赖 Logos / libsubstrate / CydiaSubstrate —— 纯 runtime 打点。
//  这样：
//    · Theos 能编（.m 就行，不需要 .xm）
//    · 原生 xcrun clang 能编（build.sh 走这条路）
//    · TrollFools / TrollStore 注入时零依赖，不会因为缺 substrate 而白屏
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "YGBlurManager.h"
#import "YGSettingsInjector.h"

static IMP YGOrigLayoutSubviews = NULL;

static void YGLayoutSubviewsHook(UITableView *self, SEL _cmd) {
    if (YGOrigLayoutSubviews) {
        ((void (*)(id, SEL))YGOrigLayoutSubviews)(self, _cmd);
    }
    [[YGSettingsInjector shared] inspectTableView:self];
}

__attribute__((constructor))
static void YGInit(void) {
    @autoreleasepool {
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

        NSLog(@"[DouyinBlur] loaded. enabled=%@ radius=%.0f",
              [YGBlurManager shared].enabled ? @"YES" : @"NO",
              [YGBlurManager shared].radius);
    }
}
