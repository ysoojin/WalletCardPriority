#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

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
@end
@interface PKPassGroupStackView : UIView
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

static NSString *const WCPDomain = @"com.ysoojin.walletcardpriority";
static BOOL WCPRedirecting = NO;

static NSString *WCPString(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static id WCPRead(NSString *key) {
    CFStringRef domain = (__bridge CFStringRef)WCPDomain;
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, domain));
}
static void WCPSync(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)WCPDomain);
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

// Match by the exact identifier selected on-device, never by card artwork or name.
static NSString *WCPFindPass(PKPassGroupsViewController *controller) {
    WCPSync();
    id enabled = WCPRead(@"Enabled");
    id selected = WCPRead(@"SelectedPass");
    if (![enabled respondsToSelector:@selector(boolValue)] || ![enabled boolValue] ||
        ![selected isKindOfClass:NSDictionary.class]) return nil;
    NSString *identifier = WCPString(selected[@"identifier"]);
    if (!identifier.length || ![controller respondsToSelector:@selector(groupsController)] ||
        ![controller respondsToSelector:@selector(isInField)] || [controller isInField]) return nil;
    PKGroupsController *groups = [controller groupsController];
    if (![groups respondsToSelector:@selector(groups)]) return nil;
    NSArray *items = [groups groups];
    if (![items isKindOfClass:NSArray.class]) return nil;
    for (PKGroup *group in items) {
        if (![group respondsToSelector:@selector(passes)]) continue;
        NSArray *passes = [group passes];
        if (![passes isKindOfClass:NSArray.class]) continue;
        for (PKPass *pass in passes) {
            if (WCPEligible(pass) && [identifier isEqualToString:pass.uniqueID]) return identifier;
        }
    }
    return nil;
}

static void WCPNotice(UIViewController *vc, NSString *title, NSString *message) {
    if (!vc.view.window || vc.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

// Wallet app only: a long press on the currently opened ordinary pass.
// No payment pass, lock-screen, reader, authentication or NFC hooks are added here.
@interface WCPWalletSelector : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) PKPassGroupsViewController *controller;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
@end
@implementation WCPWalletSelector
- (PKPass *)openedPassAtView:(UIView *)touched {
    PKPassGroupsViewController *vc = self.controller;
    if (!vc.view.window || vc.presentedViewController ||
        ![vc respondsToSelector:@selector(presentingPass)] || ![vc presentingPass] ||
        ![vc respondsToSelector:@selector(groupStackView)]) return nil;
    PKPassGroupStackView *stack = [vc groupStackView];
    if (![stack respondsToSelector:@selector(modalGroupFrontmostPass)] ||
        ![stack respondsToSelector:@selector(isPresentingPassViewFront)] ||
        ![stack isPresentingPassViewFront]) return nil;
    PKPass *displayed = [stack modalGroupFrontmostPass];
    if (!WCPEligible(displayed)) return nil;
    Class passViewClass = NSClassFromString(@"PKPassView");
    for (UIView *view = touched; view && view != vc.view; view = view.superview) {
        if (passViewClass && [view isKindOfClass:passViewClass] &&
            [view respondsToSelector:@selector(pass)]) {
            PKPass *pressed = [(PKPassView *)view pass];
            if (WCPEligible(pressed) && [displayed.uniqueID isEqualToString:pressed.uniqueID])
                return displayed;
            return nil;
        }
    }
    return nil;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return [self openedPassAtView:touch.view] != nil;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    PKPassGroupsViewController *vc = self.controller;
    CGPoint point = [gesture locationInView:vc.view];
    PKPass *pass = [self openedPassAtView:[vc.view hitTest:point withEvent:nil]];
    if (!pass) return;
    NSString *identifier = [pass.uniqueID copy];
    NSString *name = [pass respondsToSelector:@selector(localizedName)] ? WCPString(pass.localizedName) : @"";
    if (!name.length && [pass respondsToSelector:@selector(localizedDescription)]) name = WCPString(pass.localizedDescription);
    if (!name.length) name = @"선택한 패스";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"우선 패스로 지정" message:name preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"지정" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSDictionary *record = @{@"identifier": identifier, @"name": name};
        CFStringRef domain = (__bridge CFStringRef)WCPDomain;
        CFPreferencesSetAppValue(CFSTR("SelectedPass"), (__bridge CFPropertyListRef)record, domain);
        BOOL saved = CFPreferencesAppSynchronize(domain);
        id check = WCPRead(@"SelectedPass");
        BOOL verified = saved && [check isKindOfClass:NSDictionary.class] && [record isEqualToDictionary:check];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            WCPNotice(vc,
                      verified ? @"지정 완료" : @"저장 실패",
                      verified ? @"설정 → WalletCardPriority에서 사용을 켜면 적용됩니다." : @"패스를 저장하지 못했습니다. RootHide에서 지갑 트윅 설정을 확인해 주세요.");
        });
    }]];
    [vc presentViewController:alert animated:YES completion:nil];
}
@end

static char WCPSelectorKey;
%group WalletSelection
%hook PKPassGroupsViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (objc_getAssociatedObject(self, &WCPSelectorKey)) return;
    WCPWalletSelector *selector = [WCPWalletSelector new];
    selector.controller = self;
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:selector action:@selector(handleLongPress:)];
    gesture.minimumPressDuration = 0.8;
    gesture.cancelsTouchesInView = NO;
    gesture.delegate = selector;
    objc_setAssociatedObject(self, &WCPSelectorKey, selector, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.view addGestureRecognizer:gesture];
}
%end
%end

%group PopupPriority
%hook PKPassGroupsViewController
- (void)presentDefaultPaymentPassInPaymentPresentationFromButton:(BOOL)fromButton
                                                withAnimated:(BOOL)animated
                                           completionHandler:(id)completion {
    if (!fromButton || !NSThread.isMainThread || WCPRedirecting ||
        ![self respondsToSelector:@selector(presentPassWithUniqueID:animated:completionHandler:)]) {
        %orig;
        return;
    }
    NSString *identifier = nil;
    @try {
        identifier = WCPFindPass(self);
    } @catch (__unused NSException *exception) {
        NSLog(@"[WalletCardPriority] Pass lookup unavailable; using stock Wallet.");
    }
    if (!identifier.length) {
        %orig;
        return;
    }
    NSLog(@"[WalletCardPriority] Requesting preferred non-payment pass.");
    WCPRedirecting = YES;
    @try {
        [self presentPassWithUniqueID:identifier animated:animated completionHandler:completion];
    } @finally {
        WCPRedirecting = NO;
    }
}
%end
%end

%ctor {
    @autoreleasepool {
        if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){17,0,0}] ||
             [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){18,0,0}]) return;
        NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
        Class cls = NSClassFromString(@"PKPassGroupsViewController");
        if (!cls) return;
        if ([bundle isEqualToString:@"com.apple.Passbook"]) {
            if (class_getInstanceMethod(cls, @selector(viewDidAppear:))) { %init(WalletSelection); }
        } else if ([bundle isEqualToString:@"com.apple.PassbookUIService"]) {
            SEL original = @selector(presentDefaultPaymentPassInPaymentPresentationFromButton:withAnimated:completionHandler:);
            SEL alternate = @selector(presentPassWithUniqueID:animated:completionHandler:);
            if (class_getInstanceMethod(cls, original) && class_getInstanceMethod(cls, alternate)) { %init(PopupPriority); }
        }
    }
}
