//
//  YGBlurSettingsVC.m
//  DouyinBlur
//
//  分组表：第 0 组是开关，第 1 组是强度滑杆。样式全部用系统控件，跟抖音设置页的
//  原生分组视觉一致。
//

#import "YGBlurSettingsVC.h"
#import "YGBlurManager.h"

@interface YGBlurSettingsViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, strong) UISlider *slider;
@end

@implementation YGBlurSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"后台模糊";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    [self.view addSubview:self.tableView];

    self.toggle = [[UISwitch alloc] init];
    self.toggle.on = [YGBlurManager shared].enabled;
    [self.toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];

    self.slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 180, 32)];
    self.slider.minimumValue = 0.0;
    self.slider.maximumValue = 40.0;
    self.slider.value = [YGBlurManager shared].radius;
    [self.slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    // 按下抓一帧，拖动实时重糊，松手撤掉——前台也能看效果，但不会一直盖着。
    [self.slider addTarget:self action:@selector(sliderTouchDown:) forControlEvents:UIControlEventTouchDown];
    [self.slider addTarget:self action:@selector(sliderTouchUp:)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
}

#pragma mark - 表

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"开关" : @"强度";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"切到后台或进入多任务时，把抖音画面糊掉，App Switcher 的缩略图里看不穿内容。回到前台自动恢复。";
    }
    return @"0 只压暗不模糊，40 几乎看不出内容。改完下一次切后台生效。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    cell.textLabel.text = indexPath.section == 0 ? @"后台模糊" : @"模糊强度";

    if (indexPath.section == 0) {
        cell.accessoryView = self.toggle;
        cell.textLabel.textColor = [UIColor labelColor];
    } else {
        cell.accessoryView = self.slider;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", [YGBlurManager shared].radius];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    return cell;
}

#pragma mark - 交互

- (void)toggleChanged:(UISwitch *)sender {
    [YGBlurManager shared].enabled = sender.on;
    self.slider.enabled = sender.on;
    if (sender.on) {
        // 当场给个 1.2 秒预览，省得切后台验证
        [[YGBlurManager shared] beginPreview];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[YGBlurManager shared] endPreview];
        });
    }
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator impactOccurred];
    }
}

- (void)sliderTouchDown:(UISlider *)sender {
    [[YGBlurManager shared] beginPreview];
}

- (void)sliderChanged:(UISlider *)sender {
    [YGBlurManager shared].radius = sender.value;
    [[YGBlurManager shared] updatePreviewRadius:sender.value];

    // 就地改右侧读数，不 reloadRow——reload 会打断正在拖动的滑块。
    UITableViewCell *cell = [self yg_cellContainingView:sender];
    if (cell) cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", sender.value];
}

- (void)sliderTouchUp:(UISlider *)sender {
    [[YGBlurManager shared] endPreview];
}

- (UITableViewCell *)yg_cellContainingView:(UIView *)view {
    UIView *current = view;
    while (current) {
        if ([current isKindOfClass:[UITableViewCell class]]) return (UITableViewCell *)current;
        current = current.superview;
    }
    return nil;
}

@end
