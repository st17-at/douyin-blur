//
//  YGSettingsInjector.h
//  DouyinBlur
//

#import <UIKit/UIKit.h>

@interface YGSettingsInjector : NSObject

+ (instancetype)shared;

/// 对每个 UITableView 的 layoutSubviews 调用，命中抖音设置页就注入
- (void)inspectTableView:(UITableView *)tableView;

@end
