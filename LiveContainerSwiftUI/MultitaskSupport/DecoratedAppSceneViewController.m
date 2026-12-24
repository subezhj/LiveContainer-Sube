#import "DecoratedAppSceneViewController.h"
#import "ResizeHandleView.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "AppSceneViewController.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "PiPManager.h"
#import "VirtualWindowsHostView.h"
#import "../../LiveContainer/Localization.h"
#import "utils.h"

static const CGFloat LCWindowRadius = 24;
static const CGFloat LCWindowBarHeight = 36;
static const CGFloat LCResizeHandleSize = 44;
@interface DecoratedAppSceneViewController() <UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIPopoverPresentationControllerDelegate>
@property(nonatomic) NSArray* activatedVerticalConstraints;
@property(nonatomic) UIPanGestureRecognizer *moveGesture;
@property(nonatomic) NSString* dataUUID;
@property(nonatomic) int pid;
@property(nonatomic) CGRect originalFrame;
@property(nonatomic) UIButton *maximizeButton;

@property(nonatomic) UIView *lightsView;
@property(nonatomic, strong) UIView *windowSurface;
@property(nonatomic, strong) NSLayoutConstraint *surfaceTop;
@property(nonatomic, strong) NSLayoutConstraint *surfaceBottom;
@property(nonatomic) UIButton *menuButton;
@property(nonatomic) bool isAppTerminationRequested;
@property(nonatomic) BOOL cornerMenuActive;
@property(nonatomic) BOOL isMinimizing;
@property(nonatomic) BOOL barAutoHidden;
@property(nonatomic) NSUInteger barHideToken;
@property(nonatomic, strong) UIView *barRevealHandle;
@property(nonatomic, strong) NSLayoutConstraint *revealTopConstraint;
@property(nonatomic, strong) NSLayoutConstraint *revealBottomConstraint;
@property(nonatomic, strong) UILabel *moreScaleLabel;
@property(nonatomic) UIInterfaceOrientation lastWindowOrientation;
@property(nonatomic) CGRect lastWindowedMaxFrame;
- (UIButton *)windowButton:(NSString *)symbol label:(NSString *)label action:(SEL)action;
- (void)updateZoomButton;
- (NSArray<UIMenuElement *> *)windowMenuElements;
- (BOOL)barAutoHideEnabled;
- (void)scheduleBarAutoHide;
- (void)revealWindowBar;
- (void)showMorePanel;
- (void)dismissMorePanel;
- (void)updateScaleLabel;
- (void)toggleWindowOrientation;
- (void)toggleOrientationFromPanel;
@end

@implementation DecoratedAppSceneViewController
- (instancetype)initWindowName:(NSString*)windowName bundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID rootVC:(UIViewController*)rootVC {
    self = [super initWithNibName:nil bundle:nil];
    self.view = [[UIStackView alloc] initWithFrame:self.view.frame];
    [MultitaskDockManager.shared.windowHostingView addSubview:self.view];
    [rootVC addChildViewController:self];
    
    _dataUUID = dataUUID;
    _scaleRatio = 1.0;
    // A one-shot override from a "launch in a small window"
    // menu action (Ann 2026-11-27) wins over the global
    // default below and is consumed here. It carries a
    // timestamp and expires after 30 seconds: a launch
    // that never creates a window (the app was already on
    // stage and only came to the front) leaves it behind,
    // and a stale override must not leak into a later,
    // unrelated launch.
    NSNumber *maximizedOverride = [NSUserDefaults.lcUserDefaults objectForKey:@"LCNextLaunchMaximizedOverride"];
    NSTimeInterval overrideAge = NSDate.timeIntervalSinceReferenceDate - [NSUserDefaults.lcUserDefaults doubleForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    if (maximizedOverride != nil && overrideAge < 30) {
        _isMaximized = maximizedOverride.boolValue;
    } else {
        _isMaximized = [NSUserDefaults.lcUserDefaults boolForKey:@"LCLaunchMultitaskMaximized"];
    }
    if (maximizedOverride != nil) {
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverride"];
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    }
    _appSceneVC = [[AppSceneViewController alloc] initWithBundleId:bundleId dataUUID:dataUUID delegate:self];
    self.title = windowName;
    [self setupDecoratedView];
    
    [MultitaskDockManager.shared addRunningApp:windowName appUUID:dataUUID view:self.view];
    
    UIView *lightsView = [[UIView alloc] init];
    self.lightsView = lightsView;
    UIButton *close = [self windowButton:@"xmark" label:@"关闭窗口" action:@selector(closeWindow)];
    close.tintColor = UIColor.systemRedColor;
    UIButton *minimize = [self windowButton:@"minus" label:@"最小化" action:@selector(minimizeWindow)];
    self.maximizeButton = [self windowButton:@"arrow.up.left.and.arrow.down.right" label:@"最大化" action:@selector(maximizeWindow)];
    [self updateZoomButton];
    UIButton *rotateButton = [self windowButton:@"rotate.right" label:@"旋转屏幕" action:@selector(toggleWindowOrientation)];
    UIButton *menuButton = [self windowButton:@"ellipsis" label:@"更多操作" action:@selector(showMorePanel)];
    // The glass is inset vertically, leaving all five touch targets at 36 x 36.
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    glass.userInteractionEnabled = NO;
    glass.clipsToBounds = YES;
    glass.layer.cornerRadius = 16;
    glass.layer.borderWidth = 0.75;
    glass.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.48].CGColor;
    lightsView.layer.shadowColor = UIColor.blackColor.CGColor;
    lightsView.layer.shadowOpacity = 0.16;
    lightsView.layer.shadowRadius = 6;
    lightsView.layer.shadowOffset = CGSizeMake(0, 2);
    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[close, minimize, self.maximizeButton, rotateButton, menuButton]];
    controls.distribution = UIStackViewDistributionFillEqually;
    for (UIView *item in @[glass, controls]) {
        item.translatesAutoresizingMaskIntoConstraints = NO;
        [lightsView addSubview:item];
    }
    [NSLayoutConstraint activateConstraints:@[
        [glass.centerXAnchor constraintEqualToAnchor:lightsView.centerXAnchor],
        [glass.centerYAnchor constraintEqualToAnchor:lightsView.centerYAnchor],
        [glass.widthAnchor constraintEqualToConstant:180],
        [glass.heightAnchor constraintEqualToConstant:32],
        [controls.leadingAnchor constraintEqualToAnchor:lightsView.leadingAnchor],
        [controls.trailingAnchor constraintEqualToAnchor:lightsView.trailingAnchor],
        [controls.topAnchor constraintEqualToAnchor:lightsView.topAnchor],
        [controls.bottomAnchor constraintEqualToAnchor:lightsView.bottomAnchor]
    ]];
    self.menuButton = menuButton;
    [self.view insertSubview:lightsView belowSubview:self.resizeHandle];
    lightsView.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [lightsView.centerXAnchor constraintEqualToAnchor:self.navigationBar.centerXAnchor],
        [lightsView.centerYAnchor constraintEqualToAnchor:self.navigationBar.centerYAnchor],
        [lightsView.widthAnchor constraintEqualToConstant:180],
        [lightsView.heightAnchor constraintEqualToConstant:36],
    ]];
    if ([self shouldHideWindowBar]) {
        lightsView.hidden = YES;
    }

    // Animate only the presentation layer so the scene keeps its final frame.
    [self.view layoutIfNeeded];
    BOOL reduced = UIAccessibilityIsReduceMotionEnabled();
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0;
    fade.toValue = @1;
    fade.duration = reduced ? 0.14 : 0.22;
    [self.view.layer addAnimation:fade forKey:@"lc.open.fade"];
    if (!reduced) {
        CABasicAnimation *zoom = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        zoom.fromValue = @(_isMaximized ? 0.94 : 0.86);
        zoom.toValue = @1;
        zoom.duration = 0.32;
        zoom.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18 :0.85 :0.25 :1];
        [self.view.layer addAnimation:zoom forKey:@"lc.open.zoom"];
    }
    [self scheduleBarAutoHide];
    return self;
}

// MARK: - Auto-hiding window bar

- (BOOL)barAutoHideEnabled {
    if ([self shouldHideWindowBar]) return NO;
    id value = [NSUserDefaults.lcUserDefaults objectForKey:@"LCAutoHideWindowBar"];
    return value == nil ? YES : [value boolValue];
}

- (void)scheduleBarAutoHide {
    self.barHideToken += 1;
    NSUInteger token = self.barHideToken;
    if (self.barAutoHidden || ![self barAutoHideEnabled]) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DecoratedAppSceneViewController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.barHideToken != token) return;
        if (![strongSelf barAutoHideEnabled] || strongSelf.isMinimizing || strongSelf.presentedViewController ||
            strongSelf.moveGesture.state == UIGestureRecognizerStateBegan ||
            strongSelf.moveGesture.state == UIGestureRecognizerStateChanged) {
            [strongSelf scheduleBarAutoHide];
            return;
        }
        strongSelf.barAutoHidden = YES;
        [strongSelf updateVerticalConstraints];
    });
}

- (void)revealWindowBar {
    if (!self.barAutoHidden) return;
    self.barAutoHidden = NO;
    [self updateVerticalConstraints];
    [self scheduleBarAutoHide];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)revealHandleTapped {
    [self revealWindowBar];
}

// MARK: - Custom "more" panel

- (void)updateScaleLabel {
    self.moreScaleLabel.text = [NSString stringWithFormat:@"缩放 %d%%", (int)(self.scaleRatio * 100.0 + 0.5)];
}

- (UIButton *)panelButtonWithTitle:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.image = [UIImage systemImageNamed:symbol];
    config.title = title;
    config.imagePadding = 10;
    config.baseForegroundColor = UIColor.labelColor;
    config.contentInsets = NSDirectionalEdgeInsetsMake(7, 2, 7, 2);
    button.configuration = config;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)showMorePanel {
    if (self.presentedViewController) return;
    [self scheduleBarAutoHide];
    UIViewController *panel = [[UIViewController alloc] initWithNibName:nil bundle:nil];
    panel.modalPresentationStyle = UIModalPresentationPopover;
    panel.preferredContentSize = CGSizeMake(236, 224);
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [panel.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:panel.view.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:panel.view.bottomAnchor constant:-14],
        [stack.leadingAnchor constraintEqualToAnchor:panel.view.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:panel.view.trailingAnchor constant:-14]
    ]];

    UILabel *pidLabel = [[UILabel alloc] init];
    pidLabel.text = [NSString stringWithFormat:@"PID: %d", self.appSceneVC.pid];
    pidLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    pidLabel.textColor = UIColor.secondaryLabelColor;
    [stack addArrangedSubview:pidLabel];

    [stack addArrangedSubview:[self panelButtonWithTitle:@"复制 PID" symbol:@"doc.on.doc" action:@selector(copyPIDFromPanel)]];
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(self.view.window.windowScene.interfaceOrientation);
    [stack addArrangedSubview:[self panelButtonWithTitle:isLandscape ? @"切换为竖屏" : @"切换为横屏"
                                                  symbol:@"rotate.right"
                                                  action:@selector(toggleOrientationFromPanel)]];
    BOOL inPiP = [PiPManager.shared isPiPWithVC:self.appSceneVC];
    [stack addArrangedSubview:[self panelButtonWithTitle:inPiP ? @"退出画中画" : @"画中画"
                                                  symbol:@"pip.enter"
                                                  action:@selector(togglePiPFromPanel)]];

    UILabel *scaleLabel = [[UILabel alloc] init];
    scaleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    scaleLabel.textColor = UIColor.secondaryLabelColor;
    self.moreScaleLabel = scaleLabel;
    [self updateScaleLabel];
    [stack addArrangedSubview:scaleLabel];

    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = 0.5;
    slider.maximumValue = 2.0;
    slider.value = self.scaleRatio;
    [slider addTarget:self action:@selector(scaleSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:slider];

    UIPopoverPresentationController *popover = panel.popoverPresentationController;
    popover.sourceView = self.menuButton;
    popover.sourceRect = self.menuButton.bounds;
    popover.permittedArrowDirections = UIPopoverArrowDirectionUp | UIPopoverArrowDirectionDown;
    popover.delegate = self;
    [self presentViewController:panel animated:YES completion:nil];
}

- (void)dismissMorePanel {
    if (self.presentedViewController) {
        [self dismissViewControllerAnimated:YES completion:^{
            [self scheduleBarAutoHide];
        }];
    } else {
        [self scheduleBarAutoHide];
    }
}

- (void)copyPIDFromPanel {
    UIPasteboard.generalPasteboard.string = @(self.appSceneVC.pid).stringValue;
    [self dismissMorePanel];
}

- (void)toggleWindowOrientation {
    [self scheduleBarAutoHide];
    UIWindowScene *scene = self.view.window.windowScene;
    if (!scene) return;
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(scene.interfaceOrientation);
    UIInterfaceOrientationMask target = isLandscape ? UIInterfaceOrientationMaskPortrait : UIInterfaceOrientationMaskLandscape;
    [self.appSceneVC applyHostOrientation:target owner:isLandscape ? nil : self.dataUUID];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)toggleOrientationFromPanel {
    [self dismissMorePanel];
    [self toggleWindowOrientation];
}

- (void)togglePiPFromPanel {
    if ([PiPManager.shared isPiPWithVC:self.appSceneVC]) {
        [PiPManager.shared stopPiP];
    } else {
        [PiPManager.shared startPiPWithVC:self.appSceneVC];
    }
    [self dismissMorePanel];
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    [self scheduleBarAutoHide];
}

- (NSArray<UIMenuElement *> *)windowMenuElements {
    if (!self.appSceneVC.isAppRunning) {
        UIAction *terminated = [UIAction actionWithTitle:NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", nil) image:nil identifier:nil handler:^(UIAction * _Nonnull action) {}];
        terminated.attributes = UIMenuElementAttributesDisabled;
        return @[terminated];
    }
    NSString *pidText = [NSString stringWithFormat:@"PID: %d", self.pid];
    UIAction *pidHeader = [UIAction actionWithTitle:pidText image:nil identifier:nil handler:^(UIAction * _Nonnull action) {}];
    pidHeader.attributes = UIMenuElementAttributesDisabled;
    NSArray *menuItems = @[
        pidHeader,
        [UIAction actionWithTitle:@"lc.multitask.copyPid".loc image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction * _Nonnull action) {
            UIPasteboard.generalPasteboard.string = @(self.appSceneVC.pid).stringValue;
        }],
        [UIAction actionWithTitle:@"旋转屏幕" image:[UIImage systemImageNamed:@"rotate.right"] identifier:nil handler:^(UIAction * _Nonnull action) {
            [self toggleWindowOrientation];
        }],
        [UIAction actionWithTitle:@"lc.multitask.enablePip".loc image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction * _Nonnull action) {
            if ([PiPManager.shared isPiPWithVC:self.appSceneVC]) {
                [PiPManager.shared stopPiP];
            } else {
                [PiPManager.shared startPiPWithVC:self.appSceneVC];
            }
        }],
        [UICustomViewMenuElement elementWithViewProvider:^UIView *(UICustomViewMenuElement *element) {
            return [self scaleSliderViewWithTitle:@"lc.multitask.scale".loc min:0.5 max:2.0 value:self.scaleRatio stepInterval:0.01];
        }]
    ];
    return menuItems;
}


- (UIButton *)windowButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = UIColor.labelColor;
    button.accessibilityLabel = label;
    [button setPreferredSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]
                            forImageInState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    if (action) [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)updateZoomButton {
    NSString *symbol = self.isMaximized ? @"arrow.down.right.and.arrow.up.left" : @"arrow.up.left.and.arrow.down.right";
    [self.maximizeButton setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    self.maximizeButton.accessibilityLabel = self.isMaximized ? @"还原窗口" : @"最大化";
}

- (void)setupDecoratedView {
    CGFloat navBarHeight = LCWindowBarHeight;
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
    CGRect frame = CGRectMake(0, 0, isLandscape ? 480 : 320, (isLandscape ? 320 : 480) + navBarHeight);
    CGPoint rootViewCenter = self.view.superview.center;
    frame.origin = CGPointMake(rootViewCenter.x - frame.size.width / 2, rootViewCenter.y - frame.size.height / 2);
    
    if(_isMaximized) {
        CGRect maxFrame = UIEdgeInsetsInsetRect(self.view.window.frame, self.view.window.safeAreaInsets);
        // save origin as normalized coordinates
        frame.origin.x /= maxFrame.size.width;
        frame.origin.y /= maxFrame.size.height;
        self.originalFrame = frame;
    } else {
        self.view.frame = frame;
    }
    
    // Navigation bar
    UINavigationBar *navigationBar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 0, self.view.frame.size.width, navBarHeight)];
    navigationBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    // Start in the final state: updateVerticalConstraints animates over
    // 0.3s, which made the bar flash on screen when a window opens
    // maximized with the bar disabled.
    if ([self shouldHideWindowBar]) {
        navigationBar.alpha = 0;
        navigationBar.hidden = YES;
    }
    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    appearance.shadowColor = UIColor.clearColor;
    navigationBar.standardAppearance = appearance;
    navigationBar.scrollEdgeAppearance = appearance;
    navigationBar.compactAppearance = appearance;
    UINavigationItem *navigationItem = [[UINavigationItem alloc] initWithTitle:@""];
    navigationBar.items = @[navigationItem];
    
    self.view.axis = UILayoutConstraintAxisVertical;
    self.view.backgroundColor = UIColor.clearColor;
    UIView *surface = [[UIView alloc] init];
    self.windowSurface = surface;
    surface.backgroundColor = UIColor.systemBackgroundColor;
    surface.userInteractionEnabled = NO;
    surface.layer.cornerCurve = kCACornerCurveContinuous;
    surface.layer.cornerRadius = _isMaximized ? 0 : LCWindowRadius;
    surface.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:surface atIndex:0];
    self.surfaceTop = [surface.topAnchor constraintEqualToAnchor:self.view.topAnchor];
    self.surfaceBottom = [surface.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        self.surfaceTop, self.surfaceBottom,
        [surface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [surface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    self.view.layer.cornerCurve = kCACornerCurveContinuous;
    self.view.layer.cornerRadius = _isMaximized ? 0 : LCWindowRadius;
    self.view.layer.masksToBounds = YES;

    self.navigationBar = navigationBar;
    self.navigationItem = navigationBar.items.firstObject;
    if (!self.navigationBar.superview) {
        [self.view addArrangedSubview:self.navigationBar];
    }
    
    CGRect contentFrame = CGRectMake(0, 0, self.view.frame.size.width, self.view.frame.size.height - navBarHeight);
    UIView *fixedPositionContentView = [[UIView alloc] initWithFrame:contentFrame];
    self.contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if([NSUserDefaults.lcSharedDefaults boolForKey:@"LCMultitaskBottomWindowBar"]) {
        [self.view insertArrangedSubview:fixedPositionContentView atIndex:0];
    } else {
        [self.view addArrangedSubview:fixedPositionContentView];
    }
    [self.view insertSubview:fixedPositionContentView aboveSubview:self.windowSurface];
    
    self.contentView = [[UIView alloc] initWithFrame:contentFrame];
    self.contentView.layer.anchorPoint = self.contentView.layer.position = CGPointMake(0, 0);
    self.contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [fixedPositionContentView addSubview:self.contentView];
    
    // 拖动手势挂在窗口视图上、靠 delegate 只在栏的条带内生效。
    // 挂栏本身收不到触摸（Ann 2026-11-23 真机对照：隐藏操作栏
    // 时左上角把手的拖动正常，同一个 moveWindow 方法；栏在两
    // 种外观下都拖不动，整条栏——圆点区和右边空白处——都不
    // 行）。挂到窗口层能收到其所有子视图的触摸，再按落点过滤。
    UIPanGestureRecognizer *moveGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
    moveGesture.minimumNumberOfTouches = 1;
    moveGesture.maximumNumberOfTouches = 1;
    moveGesture.delegate = self;
    self.moveGesture = moveGesture;
    [self.view addGestureRecognizer:moveGesture];

    // Resize handle (idea stolen from Notes debugging window)
    UIPanGestureRecognizer *resizeGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(resizeWindow:)];
    resizeGesture.minimumNumberOfTouches = 1;
    resizeGesture.maximumNumberOfTouches = 1;
    self.resizeHandle = [[ResizeHandleView alloc] initWithFrame:CGRectMake(self.view.frame.size.width - LCResizeHandleSize, self.view.frame.size.height - LCResizeHandleSize, LCResizeHandleSize, LCResizeHandleSize)];
    self.resizeHandle.alpha = _isMaximized ? 0.0 : 1.0;
    [self.resizeHandle addGestureRecognizer:resizeGesture];
    [self.view addSubview:self.resizeHandle];

    // Small handle left behind while the floating bar auto-hides.
    UIView *revealHandle = [[UIView alloc] init];
    revealHandle.translatesAutoresizingMaskIntoConstraints = NO;
    revealHandle.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.32];
    revealHandle.layer.cornerRadius = 7;
    revealHandle.layer.cornerCurve = kCACornerCurveContinuous;
    revealHandle.layer.borderWidth = 0.5;
    revealHandle.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.25].CGColor;
    revealHandle.hidden = YES;
    revealHandle.isAccessibilityElement = YES;
    revealHandle.accessibilityLabel = @"显示窗口栏";
    revealHandle.accessibilityTraits = UIAccessibilityTraitButton;
    [revealHandle addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(revealHandleTapped)]];
    self.barRevealHandle = revealHandle;
    self.revealTopConstraint = [revealHandle.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:4];
    self.revealBottomConstraint = [revealHandle.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-4];
    [self.view addSubview:revealHandle];
    [NSLayoutConstraint activateConstraints:@[
        [revealHandle.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [revealHandle.widthAnchor constraintEqualToConstant:46],
        [revealHandle.heightAnchor constraintEqualToConstant:14],
    ]];
    
    self.windowSurface.layer.borderWidth = _isMaximized ? 0.0 : 0.5;
    self.windowSurface.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.26].CGColor;
    
    [self addChildViewController:_appSceneVC];
    [self.view insertSubview:_appSceneVC.view aboveSubview:self.windowSurface];
    _appSceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    
    // 初始布局不带动画：见 updateVerticalConstraintsAnimated 的注释。
    [self updateVerticalConstraintsAnimated:NO];
    [NSLayoutConstraint activateConstraints:@[
        [_appSceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_appSceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    
    
    NSUserDefaults *defaults = NSUserDefaults.lcSharedDefaults;

    [defaults addObserver:self forKeyPath:@"LCMultitaskBottomWindowBar" options:NSKeyValueObservingOptionNew context:NULL];
    [self updateOriginalFrame];
}


// Stolen from UIKitester
- (UIView *)scaleSliderViewWithTitle:(NSString *)title min:(CGFloat)minValue max:(CGFloat)maxValue value:(CGFloat)initialValue stepInterval:(CGFloat)step {
    UIView *containerView = [[UIView alloc] init];
    containerView.translatesAutoresizingMaskIntoConstraints = NO;
    containerView.exclusiveTouch = YES;

    UIStackView *stackView = [[UIStackView alloc] init];
    stackView.axis = UILayoutConstraintAxisVertical;
    stackView.spacing = 0.0;
    stackView.translatesAutoresizingMaskIntoConstraints = NO;
    [containerView addSubview:stackView];
    
    [NSLayoutConstraint activateConstraints:@[
        [stackView.topAnchor constraintEqualToAnchor:containerView.topAnchor constant:10.0],
        [stackView.bottomAnchor constraintEqualToAnchor:containerView.bottomAnchor constant:-8.0],
        [stackView.leadingAnchor constraintEqualToAnchor:containerView.leadingAnchor constant:16.0],
        [stackView.trailingAnchor constraintEqualToAnchor:containerView.trailingAnchor constant:-16.0]
    ]];
    
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [UIFont boldSystemFontOfSize:12.0];
    [stackView addArrangedSubview:label];
    
    _UIPrototypingMenuSlider *slider = [[_UIPrototypingMenuSlider alloc] init];
    slider.minimumValue = minValue;
    slider.maximumValue = maxValue;
    slider.value = initialValue;
    slider.stepSize = step;
    
    NSLayoutConstraint *sliderHeight = [slider.heightAnchor constraintEqualToConstant:40.0];
    sliderHeight.active = YES;
    
    [stackView addArrangedSubview:slider];
    
    [slider addTarget:self action:@selector(scaleSliderChanged:) forControlEvents:UIControlEventValueChanged];
    
    return containerView;
}

- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider {
    self.scaleRatio = slider.value;
    self.appSceneVC.scaleRatio = _scaleRatio;
    [self updateScaleLabel];
    if(self.appSceneVC.usesHostingControllerAPI) {
        self.appSceneVC.contentView.transform = CGAffineTransformMakeScale(_scaleRatio, _scaleRatio);
    } else {
        self.appSceneVC.contentView.layer.sublayerTransform = CATransform3DMakeScale(_scaleRatio, _scaleRatio, 1.0);
    }
    __weak typeof(self) weakSelf = self;
    [self.appSceneVC updateFrameWithSettingsBlock:^(UIMutableApplicationSceneSettings *settings) {
        if(weakSelf.isMaximized) {
            [weakSelf updateMaximizedSafeAreaWithSettings:settings];
        } else {
            // it seems some apps don't honor these settings so we don't cover the top of the app
            settings.peripheryInsets = UIEdgeInsetsZero;
            settings.safeAreaInsetsPortrait = UIEdgeInsetsZero;
        }
    }];
}

- (void)closeWindow {
    _isAppTerminationRequested = true;
    self.barHideToken += 1;
    if([_appSceneVC isAppRunning]) {
        [_appSceneVC terminate];
    } else {
        [self appSceneVCAppDidExit:self.appSceneVC];
    }
}

- (void)minimizeWindow {
    if (self.view.hidden || self.isMinimizing) return;
    self.isMinimizing = YES;
    self.barHideToken += 1;
    if (self.barAutoHidden) {
        self.barAutoHidden = NO;
        [self updateVerticalConstraintsAnimated:NO];
    }
    // iOS 式退场（Ann 2026-11-23 定，和入场对称）：窗口缩回悬浮
    // 坞里——帧飞到坞的方框、圆角收成图标圆角，快到时才淡出。
    // 完成后帧和圆角都复原、只留隐藏状态，切回前台的入场动画
    // 从它期望的状态接管。坞不在时沿用原来的原地缩小。
    CGRect target = [[MultitaskDockManager shared] dockHomeRect];
    if (CGRectIsEmpty(target) || !self.view.window) {
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.view.alpha = 0;
            self.view.transform = CGAffineTransformMakeScale(0.1, 0.1);
        } completion:^(BOOL finished) {
            self.isMinimizing = NO;
            if (!finished) return;
            self.view.hidden = YES;
            // A window that leaves the stage drops its tap-outside
            // scrim with it — a hidden window must never carry one
            // back in when it returns (Ann 2026-11-24).
            [self setTapOutsideScrimVisible:NO];
            self.view.transform = CGAffineTransformIdentity;
            [self.view.superview sendSubviewToBack:self.view];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
        return;
    }
    CGRect origFrame = self.view.frame;
    CGFloat origCornerRadius = self.view.layer.cornerRadius;
    CGRect targetInSuperview = [self.view.superview convertRect:target fromView:self.view.window];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.view.frame = targetInSuperview;
        self.view.layer.cornerRadius = targetInSuperview.size.height * 0.22;
    } completion:nil];
    [UIView animateWithDuration:0.12 delay:0.18 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.view.alpha = 0;
    } completion:^(BOOL finished) {
        // 无条件复原：这段可能是在切回前台的 removeAllAnimations
        // 里被同步回调的（finished=NO），入场动画紧接着就要读
        // view.frame，必须先把帧恢复成完整的窗口帧。
        self.isMinimizing = NO;
        self.view.hidden = YES;
        [self setTapOutsideScrimVisible:NO];
        self.view.frame = origFrame;
        self.view.layer.cornerRadius = origCornerRadius;
        self.view.transform = CGAffineTransformIdentity;
        [self.view.superview sendSubviewToBack:self.view];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
}

- (void)minimizeWindowPiP {
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.alpha = 0;
    } completion:^(BOOL finished) {
        self.view.hidden = YES;
        [self setTapOutsideScrimVisible:NO];
    }];
}

- (void)unminimizeWindowPiP {
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.hidden = NO;
        self.view.alpha = 1;
    } completion:nil];
}

- (void)maximizeWindow {
    void (^updateSettingsBlock)(UIMutableApplicationSceneSettings *settings);
    
    [self.view layoutIfNeeded];
    if (self.isMaximized) {
        updateSettingsBlock = ^(UIMutableApplicationSceneSettings *settings) {
            [self updateWindowedFrameWithSettings:settings];
        };
        CGRect maxFrame = UIEdgeInsetsInsetRect(self.view.window.frame, self.view.window.safeAreaInsets);
        CGRect newFrame = CGRectMake(self.originalFrame.origin.x * maxFrame.size.width, self.originalFrame.origin.y * maxFrame.size.height, self.originalFrame.size.width, self.originalFrame.size.height);
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.view.frame = newFrame;
            self.windowSurface.layer.borderWidth = 0.5;
            self.view.layer.cornerRadius = LCWindowRadius;
            self.windowSurface.layer.cornerRadius = LCWindowRadius;
            self.resizeHandle.alpha = 1;
            
            [self.appSceneVC updateSettingsWithBlock:updateSettingsBlock];
            
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            self.isMaximized = NO;
            [self updateZoomButton];
            [self updateVerticalConstraintsAnimated:NO];
            [[MultitaskDockManager shared] updateStatusBarFix];
            [self updateCornerHandles];
            [self scheduleBarAutoHide];
        }];
    } else {
        updateSettingsBlock = ^(UIMutableApplicationSceneSettings *settings) {
            [self updateMaximizedFrameWithSettings:settings];
        };
        [self updateOriginalFrame];
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.isMaximized = YES;
            [self updateZoomButton];
            [self updateVerticalConstraints];
            
            self.windowSurface.layer.borderWidth = 0;
            self.view.layer.cornerRadius = 0;
            self.windowSurface.layer.cornerRadius = 0;
            self.resizeHandle.alpha = 0;
            
            [self.appSceneVC updateSettingsWithBlock:updateSettingsBlock];
            
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            [[MultitaskDockManager shared] updateStatusBarFix];
            [self updateCornerHandles];
            [self scheduleBarAutoHide];
        }];
    }
}

- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc {
    self.barHideToken += 1;
    BOOL skipTerminationScreen = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCSkipTerminatedScreen"];
    BOOL isManual = _isAppTerminationRequested;
    if(isManual || skipTerminationScreen) {
        
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        [dock removeRunningApp:self.dataUUID];
        
        self.view.layer.masksToBounds = NO;
        // 退出不播任何动画（Ann 2026-11-22 定）：上游的 0.4 秒卷页
        // （CurlUp）已整个去掉——不管是窗口栏关闭键、红 X，还是
        // App 自己退出（崩溃、保活到期后被系统回收），窗口都直接
        // 移除，免得重开 LC 时看到莫名其妙的翻页。
        self.view.hidden = YES;
        [self.view removeFromSuperview];
        
        if(skipTerminationScreen) {
            [MultitaskRelaunchManager scheduleRelaunchIfNeededWithBundleId:self.appSceneVC.bundleId dataUUID:self.dataUUID isManualTermination:isManual];
        }
    } else {
        UILabel *label = [[UILabel alloc] initWithFrame:self.view.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.numberOfLines = 0;
        label.text = NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", @"");
        label.textAlignment = NSTextAlignmentCenter;
        [self.view insertSubview:label aboveSubview:self.windowSurface];
    }
}

- (void)appSceneVC:(AppSceneViewController*)vc didInitializeWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if(error) {
            [vc appTerminationCleanUp];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"lc.common.error".loc message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.copy".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                UIPasteboard.generalPasteboard.string = error.localizedDescription;
            }]];
            if ([error.localizedDescription containsString:@"App returned from its main function with code 0"]) {
                BOOL chinese = [NSLocale.preferredLanguages.firstObject hasPrefix:@"zh"];
                __weak typeof(self) weakSelf = self;
                [alert addAction:[UIAlertAction actionWithTitle:chinese ? @"改用单任务启动" : @"Run as single task"
                                                          style:UIAlertActionStyleDefault
                                                        handler:^(UIAlertAction * _Nonnull action) {
                    DecoratedAppSceneViewController *strongSelf = weakSelf;
                    if (!strongSelf) return;
                    NSString *bundleId = strongSelf.appSceneVC.bundleId;
                    NSString *dataUUID = strongSelf.dataUUID;
                    [strongSelf closeWindow];
                    [MultitaskRelaunchManager relaunchSingleTaskWithBundleId:bundleId dataUUID:dataUUID];
                }]];
            }
            [self presentViewController:alert animated:YES completion:nil];
        } else {
            self.pid = vc.pid;
            [self updateOriginalFrame];
            if (self.pidAvailableHandler) {
                self.pidAvailableHandler(@(self.pid), nil);
            }
        }
    });
}

- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc {
    // Set up initial settings such as frame, safe area, etc
    [self appSceneVC:vc didUpdateFromSettings:vc.presenter.scene.settings.mutableCopy transitionContext:nil lifecycleActionType:0];
}

- (void)appSceneVC:(AppSceneViewController*)vc didUpdateFromSettings:(UIMutableApplicationSceneSettings *)baseSettings transitionContext:(id)newContext lifecycleActionType:(uint32_t)actionType {
    [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        settings.userInterfaceStyle = baseSettings.userInterfaceStyle;
        settings.interfaceOrientation = baseSettings.interfaceOrientation;
        settings.deviceOrientation = baseSettings.deviceOrientation;
        settings.foreground = YES;
        
        if(self.isMaximized) {
            [self updateMaximizedFrameWithSettings:settings];
        } else {
            [self updateWindowedFrameWithSettings:settings];
        }
        CGRect newFrame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - self.navigationBar.frame.size.height/self.scaleRatio);
        
        if(UIInterfaceOrientationIsLandscape(baseSettings.interfaceOrientation)) {
            settings.frame = CGRectMake(0, 0, newFrame.size.height, newFrame.size.width);
        } else {
            settings.frame = CGRectMake(0, 0, newFrame.size.width, newFrame.size.height);
        }
    }];
}

- (void)setTapOutsideScrimVisible:(BOOL)visible {
    if (visible) {
        if (self.tapOutsideScrim || !self.navigationBar) return;
        UIView *scrim = [[UIView alloc] initWithFrame:self.view.bounds];
        scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Fade in with the dock's expansion instead of snapping
        // on: an instant full-screen dim reads as a black flash
        // (Ann 2026-11-22).
        scrim.alpha = 0;
        // The scrim must carry a slight tint: fully clear views do
        // not claim touches in this window stack (proven twice on
        // device 2026-11-22 — the clear scrim and the hidden corner
        // wedges both went dead; the earlier 0.12 red test tint
        // worked). Black 0.20 while the dock is expanded —
        // raised from 0.10 to match the quick switch's dim
        // (Ann 2026-11-30: both summon paths dim the same).
        scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.20];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapOutsideScrimTapped)];
        [scrim addGestureRecognizer:tap];
        // Insert above the scene view and its content container, below
        // the window bar and the resize handle (both direct subviews
        // of self.view and both must stay interactive).
        NSInteger barIndex = [self.view.subviews indexOfObject:self.navigationBar];
        NSInteger handleIndex = self.resizeHandle ? [self.view.subviews indexOfObject:self.resizeHandle] : NSNotFound;
        NSInteger targetIndex = (handleIndex == NSNotFound) ? barIndex : MIN(barIndex, handleIndex);
        [self.view insertSubview:scrim atIndex:targetIndex];
        self.tapOutsideScrim = scrim;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 1;
        } completion:nil];
    } else {
        UIView *scrim = self.tapOutsideScrim;
        if (!scrim) return;
        self.tapOutsideScrim = nil;
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 0;
        } completion:^(BOOL finished) {
            [scrim removeFromSuperview];
        }];
    }
}

- (void)tapOutsideScrimTapped {
    // The tap is consumed by the scrim (the guest app never sees it);
    // all it does is collapse the dock.
    [[MultitaskDockManager shared] toggleDockCollapse];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    [self.view layoutIfNeeded];
    [UIView animateWithDuration:0.3 animations:^{
        BOOL bottomWindowBar = [change[NSKeyValueChangeNewKey] boolValue];
        if(bottomWindowBar) {
            [self.view addArrangedSubview:self.navigationBar];
        } else {
            [self.view insertArrangedSubview:self.navigationBar atIndex:0];
        }
        // The floating controls track the bar's center on either edge.
        [self updateVerticalConstraints];
        
        if(_isMaximized) {
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [self updateMaximizedFrameWithSettings:settings];
            }];
        }
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        [self scheduleBarAutoHide];
    }];
}

// 窗口拖动的生效范围：只在操作栏的条带内（栏在顶还是在底
// 跟着设置走），且避开右下角的缩放把手；栏隐藏时不生效
// （左上角把手自己带拖动）。条带内包括圆点那一排——从按钮
// 上起手拖就是拖窗口，轻点仍是按钮，和上游栏内按钮的行为
// 一致。其余手势一律放行。
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.moveGesture) return YES;
    if ([self shouldHideWindowBar] || self.barAutoHidden) return NO;
    CGPoint location = [gestureRecognizer locationInView:self.view];
    CGSize size = self.view.bounds.size;
    BOOL bottomWindowBar = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCMultitaskBottomWindowBar"];
    CGRect barRect = bottomWindowBar
        ? CGRectMake(0, size.height - LCWindowBarHeight, size.width, LCWindowBarHeight)
        : CGRectMake(0, 0, size.width, LCWindowBarHeight);
    if (!CGRectContainsPoint(barRect, location)) return NO;
    if (self.resizeHandle && CGRectContainsPoint(self.resizeHandle.frame, location)) return NO;
    return YES;
}

- (void)moveWindow:(UIPanGestureRecognizer*)sender {
    if(_isMaximized) return;
    
    CGPoint point = [sender translationInView:self.view];
    [sender setTranslation:CGPointZero inView:self.view];

    self.view.center = CGPointMake(self.view.center.x + point.x, self.view.center.y + point.y);
    [self updateOriginalFrame];
    [self scheduleBarAutoHide];
}

- (void)resizeWindow:(UIPanGestureRecognizer*)sender {
    if(_isMaximized) return;
    
    CGPoint point = [sender translationInView:self.view];
    [sender setTranslation:CGPointZero inView:self.view];

    CGRect frame = self.view.frame;
    // Reserve separate touch regions even when the menu sits next to the resize handle.
    CGFloat minimumWidth = [self shouldHideWindowBar] ? 2 * LCResizeHandleSize : 232;
    frame.size.width = MAX(minimumWidth, frame.size.width + point.x);
    frame.size.height = MAX(2 * LCResizeHandleSize, frame.size.height + point.y);
    self.view.frame = frame;
    [self updateOriginalFrame];
    [self scheduleBarAutoHide];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // FIXME: how to bring view to front when touching the passthrough view?
    [self.view.superview bringSubviewToFront:self.view];
}

// 是否隐藏窗口栏（操作栏），由独立开关「隐藏操作栏」
// （LCHideWindowBar）控制（Ann 2026-11-22 定）：开 = 所有多任务
// 窗口都不显示窗口栏，不分最大化还是小窗口；关 = 窗口栏常在。
// 「默认最大化多任务窗口」（LCLaunchMultitaskMaximized）已恢复
// 原生职责，只决定窗口打开时是否最大化，不再掺和窗口栏。
- (BOOL)shouldHideWindowBar {
    return [NSUserDefaults.lcUserDefaults boolForKey:@"LCHideWindowBar"];
}

// 隐藏栏时，四个角沿用右下角弧线的旋转或镜像。触控范围保持 44 pt。
// 右上把手的点击：上下文菜单（长按）刚弹过时，这次抬手是长按
// 的收尾，不算点击最大化。这里只做最大化、不做还原（Ann
// 2026-11-23 定）：最大化后四角把手全部隐藏，这个把手根本点
// 不到，还原走展开坞里双击当前 App 图标——切换方法留在这里
// 只会让人以为能点回来。
- (void)maximizeHandleTapped {
    if (self.cornerMenuActive || self.isMaximized) return;
    [self maximizeWindow];
}

// 左下长按：关闭窗口（Ann 2026-11-23 定）。短点仍是最小化（点
// 击已设置为等长按失败才触发）；触发时中震动一下，和红点一样
// 不弹确认、即时关闭。
- (void)minimizeHandleLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self closeWindow];
}

// 右上长按的上下文菜单：内容和快捷栏箭头钮的菜单完全一致——
// 同一个延迟元素、打开时现建（PID、运行状态都是最新的）。
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggestedActions) {
        UIDeferredMenuElement *deferredMenu = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^ _Nonnull completion)(NSArray<UIMenuElement *> * _Nonnull)) {
            completion(weakSelf ? [weakSelf windowMenuElements] : @[]);
        }];
        return [UIMenu menuWithChildren:@[deferredMenu]];
    }];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    self.cornerMenuActive = YES;
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    // 菜单收起后再延迟一小会儿清零，盖住收起动画里的紧随误触。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.cornerMenuActive = NO;
    });
}

- (void)updateCornerHandles {
    BOOL active = [self shouldHideWindowBar];
    if (active && !self.moveHandle) {
        CGFloat size = 44;
        CGRect bounds = self.view.bounds;
        // 左上：移动（拖动）
        self.moveHandle = [[ResizeHandleView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
        self.moveHandle.transform = CGAffineTransformMakeRotation(M_PI);
        self.moveHandle.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        UIPanGestureRecognizer *move = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
        move.minimumNumberOfTouches = 1;
        move.maximumNumberOfTouches = 1;
        [self.moveHandle addGestureRecognizer:move];
        [self.view addSubview:self.moveHandle];
        // 右上：最大化（点击）+ 长按菜单。这里分两层：把手本体
        // 带垂直翻转（弧线转到东北角），而 UIContextMenuInteraction
        // 弹出时会接管宿主视图的 transform 做抬起动画——翻转和
        // 它压在同一个视图上，长按时弧线被扯得翻回去还变形
        // （Ann 2026-11-24 真机发现）。所以外层用一个不带任何
        // 变换的普通容器承载点击和上下文菜单，翻转把手只作子
        // 视图负责长相并关掉交互，触摸全部走容器。
        self.maximizeHandle = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width - size, 0, size, size)];
        self.maximizeHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
        ResizeHandleView *maximizeWedge = [[ResizeHandleView alloc] initWithFrame:self.maximizeHandle.bounds];
        maximizeWedge.transform = CGAffineTransformMakeScale(1, -1);
        maximizeWedge.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        maximizeWedge.userInteractionEnabled = NO;
        [self.maximizeHandle addSubview:maximizeWedge];
        [self.maximizeHandle addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(maximizeHandleTapped)]];
        // 长按呼出箭头钮的菜单（Ann 2026-11-23 定）：隐藏操作栏时
        // 没有箭头钮，菜单改走系统上下文菜单，内容用同一个延迟
        // 元素现建，和箭头钮弹出的完全一致。
        [self.maximizeHandle addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
        [self.view addSubview:self.maximizeHandle];
        // 左下：最小化（点击）
        self.minimizeHandle = [[ResizeHandleView alloc] initWithFrame:CGRectMake(0, bounds.size.height - size, size, size)];
        self.minimizeHandle.transform = CGAffineTransformMakeScale(-1, 1);
        self.minimizeHandle.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin;
        UITapGestureRecognizer *minimizeTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(minimizeWindow)];
        UILongPressGestureRecognizer *closePress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(minimizeHandleLongPressed:)];
        closePress.minimumPressDuration = 0.5;
        [minimizeTap requireGestureRecognizerToFail:closePress];
        [self.minimizeHandle addGestureRecognizer:closePress];
        [self.minimizeHandle addGestureRecognizer:minimizeTap];
        [self.view addSubview:self.minimizeHandle];
    }
    // 最大化时四角把手全撤（Ann 2026-11-22 定，左下是最后撤的）：
    // 左上移动无意义（moveWindow 直接返回），右上还原不好点，
    // 左下最小化贴着圆角也不好点。最大化后的还原走展开坞里
    // 双击当前 App 图标。
    self.moveHandle.hidden = !active || self.isMaximized;
    self.maximizeHandle.hidden = !active || self.isMaximized;
    self.minimizeHandle.hidden = !active || self.isMaximized;
}

- (void)updateVerticalConstraints {
    [self updateVerticalConstraintsAnimated:YES];
}

- (void)updateVerticalConstraintsAnimated:(BOOL)animated {
    [self.view layoutIfNeeded];
    void (^changes)(void) = ^{
        BOOL bottomWindowBar = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCMultitaskBottomWindowBar"];
        BOOL userHideBar = [self shouldHideWindowBar];
        BOOL hideWindowBar = userHideBar || self.barAutoHidden;
        CGFloat inset = (hideWindowBar || self.isMaximized) ? 0 : 14;
        self.surfaceTop.constant = bottomWindowBar ? 0 : inset;
        self.surfaceBottom.constant = bottomWindowBar ? -inset : 0;
        CGFloat navBarHeight = hideWindowBar ? 0 : LCWindowBarHeight;
        self.navigationBar.alpha = hideWindowBar ? 0 : 1;
        self.navigationBar.hidden = hideWindowBar;
        // 悬浮层的钮跟栏一起显隐（箭头钮在钮组里面，一起走）。
        self.lightsView.alpha = hideWindowBar ? 0 : 1;
        self.lightsView.hidden = hideWindowBar;
        // The reveal handle only exists for auto-hide, not for the four-corner mode.
        self.barRevealHandle.hidden = !(self.barAutoHidden && !userHideBar);
        self.revealTopConstraint.active = NO;
        self.revealBottomConstraint.active = NO;
        if (bottomWindowBar) {
            self.revealBottomConstraint.active = YES;
        } else {
            self.revealTopConstraint.active = YES;
        }
        
        // Update safe area insets
        if(self.isMaximized) {
            self.appSceneVC.shouldSkipDebounceOnce = YES;
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
        }
        
        [NSLayoutConstraint deactivateConstraints:self.activatedVerticalConstraints];
        if(bottomWindowBar) {
            self.activatedVerticalConstraints = @[
                [self.appSceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
                [self.appSceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-navBarHeight],
                [self.navigationBar.heightAnchor constraintEqualToConstant:navBarHeight]
            ];
        } else {
            self.activatedVerticalConstraints = @[
                [self.appSceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:navBarHeight],
                [self.appSceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
                [self.navigationBar.heightAnchor constraintEqualToConstant:navBarHeight]
            ];
        }
        [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];

        [self.view layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.3 animations:changes];
    } else {
        // 创建窗口时走这里（Ann 2026-11-23）：带动画的话，最大化
        // 启动时窗口帧会从屏幕顶 y=0 动画到最终位置，整窗连着快
        // 捷栏从上面滑下来。初始布局直接到位，不做动画。
        [UIView performWithoutAnimation:^{
            changes();
            [self.view layoutIfNeeded];
        }];
    }
    [self updateCornerHandles];
}

- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings {
    BOOL bottomWindowBar = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCMultitaskBottomWindowBar"];
    UIEdgeInsets safeAreaInsets = self.view.window.safeAreaInsets;
    if(self.navigationBar.hidden) {
        settings.peripheryInsets = safeAreaInsets;
        safeAreaInsets = UIEdgeInsetsZero;
    } else if(bottomWindowBar) {
        // allow the control bar to overlap the bottom safe area
        safeAreaInsets.bottom = 0;
        settings.peripheryInsets = safeAreaInsets;
        safeAreaInsets.top = safeAreaInsets.left = safeAreaInsets.right = 0;
    } else {
        settings.peripheryInsets = UIEdgeInsetsMake(0, safeAreaInsets.left, safeAreaInsets.bottom, safeAreaInsets.right);
        safeAreaInsets.bottom = safeAreaInsets.left = safeAreaInsets.right = 0;
        // 最大化顶边上移 10 点（Ann 2026-11-23 定）：圆点上沿正好落
        // 在屏幕 y=59，即系统状态栏触摸区的下边界。再多移，圆点就
        // 被状态栏那层挡住（−20 时圆点中心在 y=57、落在区内，上半
        // 截点不上，真机实证）；10 点是圆点完整可点的最大压缩量。
        safeAreaInsets.top = MAX(0, safeAreaInsets.top - 10);
    }
    
    // scale peripheryInsets to match the scale ratio
    settings.peripheryInsets = UIEdgeInsetsMake(settings.peripheryInsets.top/_scaleRatio, settings.peripheryInsets.left/_scaleRatio, settings.peripheryInsets.bottom/_scaleRatio, settings.peripheryInsets.right/_scaleRatio);
    if(UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIInterfaceOrientation currentOrientation = settings.interfaceOrientation;
        if (currentOrientation == UIInterfaceOrientationUnknown) currentOrientation = UIApp.statusBarOrientation;
        if(UIInterfaceOrientationIsLandscape(currentOrientation)) {
            safeAreaInsets.top = 0;
        }
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(settings.peripheryInsets, currentOrientation);

    } else {
        settings.safeAreaInsetsPortrait = UIEdgeInsetsMake(settings.peripheryInsets.top, settings.peripheryInsets.left, settings.peripheryInsets.bottom, settings.peripheryInsets.right);
    }
    
    safeAreaInsets.bottom = 0;
    return safeAreaInsets;
}

- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    CGRect maxFrame = UIEdgeInsetsInsetRect(self.view.window.frame, [self updateMaximizedSafeAreaWithSettings:settings]);
    self.view.frame = maxFrame;
    self.lastWindowOrientation = settings.interfaceOrientation;
    self.lastWindowedMaxFrame = maxFrame;
}

- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    UIInterfaceOrientation orientation = settings.interfaceOrientation;
    UIEdgeInsets safeAreaInsets = self.view.window.safeAreaInsets;
    CGRect maxFrame = UIEdgeInsetsInsetRect(self.view.window.frame, safeAreaInsets);
    settings.peripheryInsets = UIEdgeInsetsZero;
    settings.safeAreaInsetsPortrait = UIEdgeInsetsZero;
    // On a host rotation, rotate the window shape with the screen (swap its
    // sides) instead of leaving a tall portrait-shaped window in landscape.
    if (self.lastWindowOrientation != UIInterfaceOrientationUnknown &&
        orientation != UIInterfaceOrientationUnknown &&
        orientation != self.lastWindowOrientation &&
        !CGRectIsEmpty(self.lastWindowedMaxFrame)) {
        CGRect oldFrame = self.view.frame;
        CGRect oldMaxFrame = self.lastWindowedMaxFrame;
        CGSize size = CGSizeMake(MIN(oldFrame.size.height, maxFrame.size.width),
                                 MIN(oldFrame.size.width, maxFrame.size.height));
        CGFloat nx = oldMaxFrame.size.width > 0 ? (CGRectGetMidX(oldFrame) - oldMaxFrame.origin.x) / oldMaxFrame.size.width : 0.5;
        CGFloat ny = oldMaxFrame.size.height > 0 ? (CGRectGetMidY(oldFrame) - oldMaxFrame.origin.y) / oldMaxFrame.size.height : 0.5;
        nx = MIN(MAX(nx, 0), 1);
        ny = MIN(MAX(ny, 0), 1);
        CGPoint center = CGPointMake(maxFrame.origin.x + nx * maxFrame.size.width,
                                     maxFrame.origin.y + ny * maxFrame.size.height);
        CGRect frame = CGRectMake(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height);
        frame.origin.x = MIN(MAX(frame.origin.x, maxFrame.origin.x), CGRectGetMaxX(maxFrame) - frame.size.width);
        frame.origin.y = MIN(MAX(frame.origin.y, maxFrame.origin.y), CGRectGetMaxY(maxFrame) - frame.size.height);
        self.view.frame = frame;
        self.lastWindowOrientation = orientation;
        self.lastWindowedMaxFrame = maxFrame;
        [self updateOriginalFrame];
        return;
    }
    CGRect newFrame = CGRectMake(self.originalFrame.origin.x * maxFrame.size.width, self.originalFrame.origin.y * maxFrame.size.height, self.originalFrame.size.width, self.originalFrame.size.height);
    CGPoint center = self.view.center;
    CGRect frame = CGRectZero;
    frame.size.width = MIN(newFrame.size.width, maxFrame.size.width);
    frame.size.height = MIN(newFrame.size.height, maxFrame.size.height);
    CGFloat oobOffset = MAX(30, frame.size.width - 30);
    frame.origin.x = MAX(maxFrame.origin.x - oobOffset, MIN(CGRectGetMaxX(maxFrame) - frame.size.width + oobOffset, center.x - frame.size.width / 2));
    frame.origin.y = MAX(maxFrame.origin.y, MIN(center.y - frame.size.height / 2, CGRectGetMaxY(maxFrame) - frame.size.height));
    [UIView animateWithDuration:0.3 animations:^{
        self.view.frame = frame;
    }];
    self.lastWindowOrientation = orientation;
    self.lastWindowedMaxFrame = maxFrame;
}

- (void)updateOriginalFrame {
    if(_isMaximized) return;
    CGRect maxFrame = UIEdgeInsetsInsetRect(self.view.window.frame, self.view.window.safeAreaInsets);
    // save origin as normalized coordinates
    self.originalFrame = CGRectMake(self.view.frame.origin.x / maxFrame.size.width, self.view.frame.origin.y / maxFrame.size.height, self.view.frame.size.width, self.view.frame.size.height);
}

@end
