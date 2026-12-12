//
//  YGSettingsInjector.m
//  DouyinBlur
//
//  做法：抖音设置页的类名混淆得很厉害，靠类名 hook 会随版本翻车。
//  这里用"运行时嗅探 + 数据源/代理中转"：
//    1. 每个 UITableView 布局时往上找宿主 UIViewController；
//    2. 命中"标题=设置 / 类名含 setting"就认作设置页；
//    3. 把 tableView 的 dataSource / delegate 换成我们的中转对象，
//       原始数据源分组索引完全不变（我们永远挂在最后一组），
//       所以老分组的下标不需要改动，转发是零风险的；
//    4. 在最后一组插入两行：开关 + 强度滑杆。
//

#import "YGSettingsInjector.h"
#import "YGBlurSettingsVC.h"
#import "YGBlurManager.h"
#import <objc/runtime.h>

static const void *kYGProxyKey   = &kYGProxyKey;
static const void *kYGCheckedKey = &kYGCheckedKey;


#pragma mark - 宿主控制器

/// 顺着响应链往上找宿主控制器：表格自己、proxy、内容视图都不算。
static UIViewController *YGViewControllerForTableView(UITableView *tableView) {
    UIResponder *responder = tableView;
    while (responder) {
        if ([responder isKindOfClass:[UIViewController class]]) return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

#pragma mark - 中转数据源

@interface YGTableProxy : NSObject <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, weak) id originalDataSource;
@property (nonatomic, weak) id originalDelegate;
@property (nonatomic, weak) UITableView *tableView;
@end

@implementation YGTableProxy

/// 原始数据源的分组数量 == 我们插入组的下标（我们永远排最后）
- (NSInteger)yg_originalSectionCount {
    id ds = self.originalDataSource;
    UITableView *tv = self.tableView;
    if ([ds respondsToSelector:@selector(numberOfSectionsInTableView:)]) {
        return [ds numberOfSectionsInTableView:tv];
    }
    return 1;
}

- (BOOL)yg_isOwnSection:(NSInteger)section {
    return section >= [self yg_originalSectionCount];
}

#pragma mark UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self yg_originalSectionCount] + 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self yg_isOwnSection:section]) return 1;

    id ds = self.originalDataSource;
    if ([ds respondsToSelector:@selector(tableView:numberOfRowsInSection:)]) {
        return [ds tableView:tableView numberOfRowsInSection:section];
    }
    return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) {
        return [self yg_cellForRow:indexPath.row tableView:tableView];
    }

    id ds = self.originalDataSource;
    if ([ds respondsToSelector:@selector(tableView:cellForRowAtIndexPath:)]) {
        return [ds tableView:tableView cellForRowAtIndexPath:indexPath];
    }
    return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self yg_isOwnSection:section]) return @"插件";

    id ds = self.originalDataSource;
    if ([ds respondsToSelector:@selector(tableView:titleForHeaderInSection:)]) {
        return [ds tableView:tableView titleForHeaderInSection:section];
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self yg_isOwnSection:section]) return nil;

    id ds = self.originalDataSource;
    if ([ds respondsToSelector:@selector(tableView:titleForFooterInSection:)]) {
        return [ds tableView:tableView titleForFooterInSection:section];
    }
    return nil;
}

#pragma mark UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) return 52.0;

    id d = self.originalDelegate;
    if ([d respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)]) {
        return [d tableView:tableView heightForRowAtIndexPath:indexPath];
    }
    id ds = self.originalDataSource;
    if ([ds respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)]) {
        return [ds tableView:tableView heightForRowAtIndexPath:indexPath];
    }
    return tableView.rowHeight;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self yg_pushSettingsFromTableView:tableView];
        return;
    }

    id d = self.originalDelegate;
    if ([d respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
        [d tableView:tableView didSelectRowAtIndexPath:indexPath];
    }
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) return indexPath;

    id d = self.originalDelegate;
    if ([d respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)]) {
        return [d tableView:tableView willSelectRowAtIndexPath:indexPath];
    }
    return indexPath;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) return;

    id d = self.originalDelegate;
    if ([d respondsToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)]) {
        [d tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self yg_isOwnSection:indexPath.section]) return NO;

    id d = self.originalDelegate;
    if ([d respondsToSelector:@selector(tableView:canEditRowAtIndexPath:)]) {
        return [d tableView:tableView canEditRowAtIndexPath:indexPath];
    }
    return NO;
}

#pragma mark 其余方法原样转发

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) return YES;
    if ([self.originalDataSource respondsToSelector:aSelector]) return YES;
    if ([self.originalDelegate respondsToSelector:aSelector]) return YES;
    return NO;
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
    if ([self.originalDataSource respondsToSelector:aSelector]) return self.originalDataSource;
    if ([self.originalDelegate respondsToSelector:aSelector]) return self.originalDelegate;
    return nil;
}

#pragma mark 我们自己的两行

- (UITableViewCell *)yg_cellForRow:(NSInteger)row tableView:(UITableView *)tableView {
    // 跟原生设置页的行一致：左侧标题、右侧当前状态、最右箭头。
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = @"后台模糊";
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.textLabel.textColor = [UIColor labelColor];

    YGBlurManager *manager = [YGBlurManager shared];
    cell.detailTextLabel.text = manager.enabled
        ? [NSString stringWithFormat:@"开 · %.0f", manager.radius]
        : @"关";
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)yg_pushSettingsFromTableView:(UITableView *)tableView {
    UIViewController *host = YGViewControllerForTableView(tableView);
    YGBlurSettingsViewController *page = [[YGBlurSettingsViewController alloc] init];

    UINavigationController *nav = host.navigationController;
    if (nav) {
        [nav pushViewController:page animated:YES];
        return;
    }

    // 抖音设置页没有导航控制器时（少见），自己包一层模态推出来。
    page.modalPresentationStyle = UIModalPresentationPageSheet;
    UINavigationController *wrapper = [[UINavigationController alloc] initWithRootViewController:page];
    page.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(yg_dismissSettings)];
    [host presentViewController:wrapper animated:YES completion:nil];
}

- (void)yg_dismissSettings {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) { window = candidate; break; }
        }
        if (window) break;
    }
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    [top dismissViewControllerAnimated:YES completion:nil];
}

- (UITableViewCell *)yg_cellContainingView:(UIView *)view {
    UIView *v = view;
    while (v) {
        if ([v isKindOfClass:[UITableViewCell class]]) return (UITableViewCell *)v;
        v = v.superview;
    }
    return nil;
}

@end

#pragma mark - 嗅探与注入

@interface YGSettingsInjector ()
@end

@implementation YGSettingsInjector

+ (instancetype)shared {
    static YGSettingsInjector *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[YGSettingsInjector alloc] init];
    });
    return instance;
}

- (void)inspectTableView:(UITableView *)tableView {
    if (objc_getAssociatedObject(tableView, kYGProxyKey)) return;   // 已注入
    if (!tableView.window) return;                                  // 还没上屏
    if (tableView.numberOfSections < 1) return;                      // 数据还没加载完
    if (objc_getAssociatedObject(tableView, kYGCheckedKey)) return; // 已判定不是设置页

    UIViewController *host = YGViewControllerForTableView(tableView);
    if (!host) return;

    if (![self isSettingsController:host]) {
        // 标题还没设好时不写死结论，留给下一次布局再判一次
        if (host.title.length > 0) {
            objc_setAssociatedObject(tableView, kYGCheckedKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    [self installOnTableView:tableView];
}

/// 顺着响应链往上找宿主控制器


- (BOOL)isSettingsController:(UIViewController *)vc {
    // 1) 标题命中
    NSString *title = vc.title;
    if (title.length) {
        for (NSString *word in @[ @"设置", @"設定", @"Settings", @"更多设置" ]) {
            if ([title isEqualToString:word] || [title containsString:word]) return YES;
        }
    }

    // 2) 类名兜底（抖音各版本命名不完全一致）
    NSString *className = NSStringFromClass(vc.class);
    if (className.length) {
        NSString *lower = className.lowercaseString;
        if ([lower containsString:@"setting"]) return YES;
    }

    return NO;
}

- (void)installOnTableView:(UITableView *)tableView {
    YGTableProxy *proxy = [[YGTableProxy alloc] init];
    proxy.originalDataSource = tableView.dataSource;
    proxy.originalDelegate = tableView.delegate;
    proxy.tableView = tableView;

    // 中转对象必须强引用，否则表格的 weak 引用会立刻悬空
    objc_setAssociatedObject(tableView, kYGProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    tableView.dataSource = proxy;
    tableView.delegate = proxy;

    NSLog(@"[DouyinBlur] 已在 %@ 注入设置项", NSStringFromClass([tableView class]));

    // 在 layoutSubviews 里调 reloadData 会撞内部一致性断言，推到下一个 runloop
    dispatch_async(dispatch_get_main_queue(), ^{
        UITableView *tv = proxy.tableView;
        if (!tv) return;
        [UIView performWithoutAnimation:^{
            [tv reloadData];
        }];
    });
}

@end
