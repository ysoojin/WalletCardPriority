#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "WCPSharedStore.h"

// Only UI presentation selectors found in the iOS 17 runtime headers.
@interface PKPass : NSObject
@property (nonatomic, readonly) NSString *uniqueID;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSString *localizedDescription;
@property (nonatomic, readonly) NSString *organizationName;
@property (nonatomic, readonly) NSUInteger passType;
@property (nonatomic, readonly) id paymentPass;
@property (nonatomic, readonly) id secureElementPass;
- (BOOL)isExpired;
- (BOOL)isVoided;
@end
@interface PKGroup : NSObject
- (NSArray<PKPass *> *)passes;
@end
@interface PKGroupsController : NSObject
- (NSArray<PKGroup *> *)groups;
- (PKPass *)passWithUniqueID:(NSString *)identifier;
@end
@interface PKPassPresentationContext : NSObject
- (BOOL)wasForcedFromButton;
- (BOOL)isFieldDetect;
- (BOOL)isPostPayment;
@end
@interface PKPassGroupStackView : UIView
- (PKGroupsController *)groupsController;
- (PKPass *)modalGroupFrontmostPass;
- (BOOL)isPresentingPassViewFront;
@end
@interface PKPassView : UIView
- (PKPass *)pass;
@end
@interface PKPassGroupsViewController : UIViewController
- (BOOL)presentingPass;
- (PKPassGroupStackView *)groupStackView;
- (PKGroupsController *)groupsController;
- (BOOL)isInField;
- (void)presentDefaultPaymentPassInPaymentPresentationFromButton:(BOOL)fromButton
                                                withAnimated:(BOOL)animated
                                           completionHandler:(id)completion;
- (void)presentPassWithUniqueID:(NSString *)identifier
                       animated:(BOOL)animated
              completionHandler:(id)completion;
@end

static BOOL WCPRedirecting = NO;
static BOOL WCPDidRedirect = NO;

static NSString *WCPString(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static BOOL WCPEligible(PKPass *pass) {
    if (![pass isKindOfClass:NSClassFromString(@"PKPass")] ||
        ![pass respondsToSelector:@selector(passType)] ||
        ![pass respondsToSelector:@selector(paymentPass)] ||
        ![pass respondsToSelector:@selector(secureElementPass)] ||
        ![pass respondsToSelector:@selector(isExpired)] ||
        ![pass respondsToSelector:@selector(isVoided)] ||
        ![pass respondsToSelector:@selector(uniqueID)]) return NO;
    return pass.passType == 0 && !pass.paymentPass && !pass.secureElementPass &&
        ![pass isExpired] && ![pass isVoided] && WCPString(pass.uniqueID).length > 0;
}

// Match the exact identifier selected on-device, only among existing non-payment passes.
static PKPass *WCPPassInGroups(PKGroupsController *groups, NSString *identifier) {
    if (!identifier.length || ![groups respondsToSelector:@selector(groups)]) return nil;
    NSArray *items = [groups groups];
    if (![items isKindOfClass:NSArray.class]) return nil;
    for (PKGroup *group in items) {
        if (![group respondsToSelector:@selector(passes)]) continue;
        NSArray *passes = [group passes];
        if (![passes isKindOfClass:NSArray.class]) continue;
        for (PKPass *pass in passes) {
            if ([pass respondsToSelector:@selector(uniqueID)] &&
                [identifier isEqualToString:pass.uniqueID]) return pass;
        }
    }
    return nil;
}
static NSString *WCPFindInGroups(PKGroupsController *groups) {
    if (!WCPStoreEnabled()) { WCPStoreStatus(@"사용 꺼짐"); return nil; }
    NSString *identifier = WCPString(WCPStoreSelection()[@"identifier"]);
    if (!identifier.length) { WCPStoreStatus(@"저장된 패스 없음"); return nil; }
    if (!WCPEligible(WCPPassInGroups(groups, identifier))) {
        WCPStoreStatus(@"선택 패스가 팝업 목록에 없음");
        return nil;
    }
    return identifier;
}
static NSString *WCPFindPass(PKPassGroupsViewController *controller) {
    if (![controller respondsToSelector:@selector(groupsController)] ||
        ![controller respondsToSelector:@selector(isInField)] || [controller isInField]) {
        WCPStoreStatus(@"패스 목록 조회 불가 또는 리더기 감지 중");
        return nil;
    }
    return WCPFindInGroups([controller groupsController]);
}

// Respect native presentation contexts and never modify authentication, field
// detection, payment state, default payment settings or NFC behavior.
// A genuine Side-button double press can launch Wallet without setting
// wasForcedFromButton on the presentation context. Record that physical
// action in SpringBoard and consume its short-lived marker at most once.
static NSDictionary *WCPFreshButtonEvent(void) {
    NSDictionary *event = WCPStoreRead(@"button-event");
    NSString *nonce = WCPString(event[@"nonce"]);
    id uptime = event[@"uptime"];
    if (!nonce.length || ![uptime isKindOfClass:NSNumber.class]) return nil;
    NSTimeInterval age = NSProcessInfo.processInfo.systemUptime - [uptime doubleValue];
    if (age < 0 || age > 6.0) return nil;
    if ([nonce isEqualToString:WCPString(WCPStoreRead(@"button-consumed")[@"nonce"])]) return nil;
    return event;
}
static BOOL WCPConsumeButtonEvent(NSDictionary *event) {
    NSString *nonce = WCPString(event[@"nonce"]);
    return nonce.length && WCPStoreWrite(@"button-consumed", @{@"nonce":nonce});
}
static BOOL WCPContextIsSafeForManualPresentation(PKPassPresentationContext *context) {
    // No replacement when the original context is absent, reader-triggered,
    // post-payment, or otherwise cannot be classified.
    return [context respondsToSelector:@selector(wasForcedFromButton)] &&
        [context respondsToSelector:@selector(isFieldDetect)] &&
        [context respondsToSelector:@selector(isPostPayment)] &&
        ![context isFieldDetect] && ![context isPostPayment];
}
static NSString *WCPAlternateForContext(PKGroupsController *groups, NSString *incoming,
                                         PKPassPresentationContext *context, NSString *route) {
    if (WCPRedirecting || WCPDidRedirect || !NSThread.isMainThread) return nil;
    if (!WCPContextIsSafeForManualPresentation(context)) {
        WCPStoreStatus([route stringByAppendingString:@": 컨텍스트 없음 또는 리더기/결제 후"]);
        return nil;
    }
    NSDictionary *event = WCPFreshButtonEvent();
    BOOL nativeButton = [context wasForcedFromButton];
    if (!nativeButton && !event) {
        WCPStoreStatus([route stringByAppendingString:@": 측면 버튼 신호 없음"]);
        return nil;
    }
    @try {
        // If an explicit non-payment pass was requested, respect it.
        if (WCPString(incoming).length) {
            PKPass *current = WCPPassInGroups(groups, incoming);
            if (!current || ![current respondsToSelector:@selector(paymentPass)] || !current.paymentPass) {
                WCPStoreStatus([route stringByAppendingString:@": 결제 패스 기본 표시 아님"]);
                return nil;
            }
        }
        NSString *preferred = WCPFindInGroups(groups);
        if (preferred.length) {
            if (event && !WCPConsumeButtonEvent(event) && !nativeButton) {
                WCPStoreStatus([route stringByAppendingString:@": 버튼 신호 소비 실패"]);
                return nil;
            }
            WCPDidRedirect = YES;
            WCPStoreStatus([route stringByAppendingString:nativeButton ? @": 우선 표시 요청" : @": 측면 버튼 우선 표시 요청"]);
        }
        return preferred;
    } @catch (__unused NSException *exception) {
        WCPStoreStatus([route stringByAppendingString:@": 패스 조회 예외"]);
        return nil;
    }
}
static void WCPNotice(UIViewController *vc, NSString *title, NSString *message) {
    if (!vc.view.window || vc.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

// Wallet app only: an explicit button, independent of card gesture recognizers.
// Read only passes already exposed to the Wallet app through its own pass library.
@interface NSObject (WCPPassLibraryUI)
+ (id)sharedInstance;
- (NSArray *)passes;
@end

static NSArray<PKPass *> *WCPWalletPasses(void) {
    @try {
        Class libraryClass = NSClassFromString(@"PKPassLibrary");
        if (![libraryClass respondsToSelector:@selector(sharedInstance)]) return @[];
        id library = [libraryClass sharedInstance];
        if (![library respondsToSelector:@selector(passes)]) return @[];
        NSArray *passes = [library passes];
        if (![passes isKindOfClass:NSArray.class]) return @[];
        NSMutableArray *results = [NSMutableArray array];
        NSMutableSet *identifiers = [NSMutableSet set];
        for (PKPass *pass in passes) {
            if (WCPEligible(pass) && ![identifiers containsObject:pass.uniqueID]) {
                [results addObject:pass];
                [identifiers addObject:pass.uniqueID];
            }
        }
        return results;
    } @catch (__unused NSException *exception) {
        return @[];
    }
}

static UIViewController *WCPTopController(UIViewController *vc) {
    while (vc) {
        UIViewController *next = vc.presentedViewController;
        if (!next && [vc isKindOfClass:UINavigationController.class]) next = [(UINavigationController *)vc visibleViewController];
        if (!next && [vc isKindOfClass:UITabBarController.class]) next = [(UITabBarController *)vc selectedViewController];
        if (!next || next == vc) return vc;
        vc = next;
    }
    return nil;
}

static NSString *WCPPassName(PKPass *pass) {
    NSString *name = [pass respondsToSelector:@selector(localizedName)] ? WCPString(pass.localizedName) : @"";
    if (!name.length && [pass respondsToSelector:@selector(localizedDescription)]) name = WCPString(pass.localizedDescription);
    return name.length ? name : @"이름 없는 패스";
}

static void WCPSavePass(UIViewController *vc, NSString *identifier, NSString *name) {
    NSDictionary *record = @{@"identifier": identifier, @"name": name};
    BOOL verified = WCPStoreSetSelection(record);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        WCPNotice(vc, verified ? @"지정 완료" : @"저장 실패",
            verified ? @"설정 → WalletCardPriority에서 사용을 켜세요." : @"공유 저장소에 기록하지 못했습니다. 설정에서 저장 상태를 확인해 주세요.");
    });
}

@interface WCPWalletSelector : NSObject
@property(nonatomic, weak) UIViewController *root;
@property(nonatomic, weak) UIButton *button;
- (void)choosePass:(UIButton *)sender;
@end
@implementation WCPWalletSelector
- (void)choosePass:(UIButton *)sender {
    UIViewController *vc = WCPTopController(self.root);
    if (!vc.view.window || [vc isKindOfClass:UIAlertController.class]) return;
    NSArray<PKPass *> *passes = WCPWalletPasses();
    if (!passes.count) {
        WCPNotice(vc, @"일반 패스 없음", @"지갑에서 선택 가능한 일반 패스를 찾지 못했습니다. 패스가 등록되어 있는지 확인해 주세요.");
        return;
    }
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"우선 패스 선택"
        message:@"이미 지갑에 등록된 패스 중 하나를 선택하세요." preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger index = 0;
    for (PKPass *pass in passes) {
        NSString *identifier = [pass.uniqueID copy];
        NSString *name = WCPPassName(pass);
        NSString *org = [pass respondsToSelector:@selector(organizationName)] ? WCPString(pass.organizationName) : @"";
        NSString *title = org.length && ![name isEqualToString:org] ? [NSString stringWithFormat:@"%@ · %@", name, org] : name;
        index++;
        NSString *label = [NSString stringWithFormat:@"%lu. %@", (unsigned long)index, title];
        [picker addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            WCPSavePass(vc, identifier, name);
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.sourceView = sender;
        picker.popoverPresentationController.sourceRect = sender.bounds;
    }
    [vc presentViewController:picker animated:YES completion:nil];
}
@end

static char WCPSelectorKey;
static void WCPInstallWalletButton(void) {
    if (!NSThread.isMainThread) return;
    if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.Passbook"]) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState == UISceneActivationStateBackground ||
            scene.activationState == UISceneActivationStateUnattached) continue;
        for (UIWindow *window in [(UIWindowScene *)scene windows]) {
            if (!window.isKeyWindow || window.hidden || window.windowLevel != UIWindowLevelNormal) continue;
            UIViewController *root = window.rootViewController;
            if (!root.isViewLoaded || root.view.window != window) continue;
            WCPWalletSelector *selector = objc_getAssociatedObject(root, &WCPSelectorKey);
            if (selector.button.superview == root.view) {
                [root.view bringSubviewToFront:selector.button];
                continue;
            }
            if (!selector) selector = [WCPWalletSelector new];
            selector.root = root;
            UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
            config.title = @"우선 패스 선택";
            config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
            config.baseBackgroundColor = UIColor.systemBlueColor;
            config.contentInsets = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
            UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
            button.accessibilityLabel = @"WalletCardPriority 우선 패스 선택";
            button.translatesAutoresizingMaskIntoConstraints = NO;
            [button addTarget:selector action:@selector(choosePass:) forControlEvents:UIControlEventTouchUpInside];
            selector.button = button;
            objc_setAssociatedObject(root, &WCPSelectorKey, selector, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [root.view addSubview:button];
            [NSLayoutConstraint activateConstraints:@[
                [button.trailingAnchor constraintEqualToAnchor:root.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
                [button.bottomAnchor constraintEqualToAnchor:root.view.safeAreaLayoutGuide.bottomAnchor constant:-12],
                [button.heightAnchor constraintGreaterThanOrEqualToConstant:44]
            ]];
        }
    }
}
static void WCPScheduleWalletButton(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ WCPInstallWalletButton(); });
}

%group WalletSelection
%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    WCPScheduleWalletButton();
}
%end
%end

%group PopupPriority
%hook PKPassGroupsViewController
- (void)presentDefaultPaymentPassInPaymentPresentationFromButton:(BOOL)fromButton
                                                withAnimated:(BOOL)animated
                                           completionHandler:(id)completion {
    if (WCPDidRedirect || WCPRedirecting || !NSThread.isMainThread) { %orig; return; }
    if (!fromButton) { WCPStoreStatus(@"기본 표시: 버튼 아님"); %orig; return; }
    if (![self respondsToSelector:@selector(presentPassWithUniqueID:animated:completionHandler:)]) { %orig; return; }
    NSString *identifier = nil;
    @try { identifier = WCPFindPass(self); }
    @catch (__unused NSException *exception) { WCPStoreStatus(@"기본 표시: 패스 조회 예외"); }
    if (!identifier.length) { %orig; return; }
    WCPStoreStatus(@"기본 표시: 우선 표시 요청");
    NSDictionary *event = WCPFreshButtonEvent();
    if (event) WCPConsumeButtonEvent(event);
    WCPDidRedirect = YES;
    WCPRedirecting = YES;
    @try {
        [self presentPassWithUniqueID:identifier animated:animated completionHandler:completion];
    } @finally {
        WCPRedirecting = NO;
    }
}
%end
%end

%group ControllerContext
%hook PKPassGroupsViewController
- (void)presentPassWithUniqueID:(NSString *)identifier context:(PKPassPresentationContext *)context
                       animated:(BOOL)animated completionHandler:(id)completion {
    NSString *preferred = nil;
    if ([self respondsToSelector:@selector(groupsController)] &&
        [self respondsToSelector:@selector(isInField)] && ![self isInField]) {
        preferred = WCPAlternateForContext([self groupsController], identifier, context, @"컨트롤러");
    }
    %orig(preferred ?: identifier, context, animated, completion);
}
%end
%end

%group StackContext
%hook PKPassGroupStackView
- (void)presentPassWithUniqueID:(NSString *)identifier withContext:(PKPassPresentationContext *)context animated:(BOOL)animated {
    NSString *preferred = nil;
    if ([self respondsToSelector:@selector(groupsController)]) {
        preferred = WCPAlternateForContext([self groupsController], identifier, context, @"카드 스택");
    }
    %orig(preferred ?: identifier, context, animated);
}
%end
%end

%group RemoteDiagnostics
%hook PKPaymentRemoteAlertViewController
- (void)configureWithContext:(id)context completion:(id)completion {
    WCPDidRedirect = NO;
    WCPStoreStatus(@"팝업 활성화");
    %orig;
}
- (void)_presentPassAnimated:(BOOL)animated externalizedContext:(id)context completion:(id)completion {
    if (!WCPDidRedirect) WCPStoreStatus(@"팝업 표시 진입");
    %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    WCPDidRedirect = NO;
}
%end
%end

// SpringBoard only: observe the existing double-press action, never intercept
// or modify the hardware event, Wallet authorization, or payment handling.
%group SideButtonObserver
%hook SBLockHardwareButtonActions
- (void)performDoublePressActions {
    if (WCPStoreEnabled()) {
        NSDictionary *event = @{@"nonce":NSUUID.UUID.UUIDString,
            @"uptime":@(NSProcessInfo.processInfo.systemUptime), @"date":[NSDate date]};
        BOOL saved = WCPStoreWrite(@"button-event", event);
        WCPStoreWrite(@"button-status", @{@"status":saved ? @"측면 버튼 감지됨" : @"버튼 신호 저장 실패",
                                        @"date":[NSDate date]});
    }
    %orig;
}
%end
%end

%ctor {
    @autoreleasepool {
        if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){17,0,0}] ||
             [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){18,0,0}]) return;
        NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
        if ([bundle isEqualToString:@"com.apple.springboard"]) {
            Class lockActions = NSClassFromString(@"SBLockHardwareButtonActions");
            if (lockActions && class_getInstanceMethod(lockActions, @selector(performDoublePressActions))) {
                %init(SideButtonObserver);
                WCPStoreWrite(@"button-status", @{@"status":@"측면 버튼 트윅 로드됨", @"date":[NSDate date]});
                // Invalidate a prior process's marker on respring.
                WCPStoreWrite(@"button-event", @{});
            } else {
                WCPStoreWrite(@"button-status", @{@"status":@"측면 버튼 메서드 미확인", @"date":[NSDate date]});
            }
        } else if ([bundle isEqualToString:@"com.apple.Passbook"]) {
            %init(WalletSelection);
            NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
            [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) { WCPScheduleWalletButton(); }];
            [center addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n) { WCPScheduleWalletButton(); }];
            WCPScheduleWalletButton();
            NSLog(@"[WalletCardPriority] Wallet selection interface loaded.");
        } else if ([bundle isEqualToString:@"com.apple.PassbookUIService"]) {
            Class cls = NSClassFromString(@"PKPassGroupsViewController");
            if (!cls) {
                dlopen("/System/Library/PrivateFrameworks/PassKitUI.framework/PassKitUI", RTLD_LAZY);
                cls = NSClassFromString(@"PKPassGroupsViewController");
            }
            SEL original = @selector(presentDefaultPaymentPassInPaymentPresentationFromButton:withAnimated:completionHandler:);
            SEL alternate = @selector(presentPassWithUniqueID:animated:completionHandler:);
            BOOL hooked = NO;
            if (cls && class_getInstanceMethod(cls, original) && class_getInstanceMethod(cls, alternate)) {
                %init(PopupPriority);
                hooked = YES;
            }
            if (cls && class_getInstanceMethod(cls, @selector(presentPassWithUniqueID:context:animated:completionHandler:))) {
                %init(ControllerContext);
                hooked = YES;
            }
            Class stack = NSClassFromString(@"PKPassGroupStackView");
            if (stack && class_getInstanceMethod(stack, @selector(presentPassWithUniqueID:withContext:animated:))) {
                %init(StackContext);
                hooked = YES;
            }
            Class remote = NSClassFromString(@"PKPaymentRemoteAlertViewController");
            if (remote && class_getInstanceMethod(remote, @selector(configureWithContext:completion:)) &&
                class_getInstanceMethod(remote, @selector(_presentPassAnimated:externalizedContext:completion:)) &&
                class_getInstanceMethod(remote, @selector(viewDidDisappear:))) {
                %init(RemoteDiagnostics);
                hooked = YES;
            }
            WCPStoreStatus(hooked ? @"팝업 다중 경로 로드됨" : @"팝업 메서드 미확인");
        }
    }
}
