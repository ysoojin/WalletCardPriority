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
@interface PKPassGroupsViewController : UIViewController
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
static NSString *WCPTrim(id value) {
    return [value isKindOfClass:NSString.class]
        ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
}

static NSDictionary *WCPPreferences(void) {
    CFStringRef domain = (__bridge CFStringRef)WCPDomain;
    CFPreferencesAppSynchronize(domain);
    NSArray *keys = @[@"Enabled", @"PassName", @"Organization"];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, domain));
        if (value) result[key] = value;
    }
    return result;
}

// Restrict to eligible, already-present, non-payment passes. Never set a
// payment default, alter authentication state, or change NFC/session methods.
static NSString *WCPFindPass(PKPassGroupsViewController *controller, NSDictionary *prefs) {
    NSString *name = WCPTrim(prefs[@"PassName"]);
    NSString *org = WCPTrim(prefs[@"Organization"]);
    if (![prefs[@"Enabled"] respondsToSelector:@selector(boolValue)] ||
        ![prefs[@"Enabled"] boolValue] || name.length == 0) return nil;
    if (![controller respondsToSelector:@selector(groupsController)] ||
        ![controller respondsToSelector:@selector(isInField)] ||
        [controller isInField]) return nil;

    PKGroupsController *groups = [controller groupsController];
    if (![groups respondsToSelector:@selector(groups)]) return nil;
    NSArray *items = [groups groups];
    if (![items isKindOfClass:NSArray.class]) return nil;
    NSMutableSet<NSString *> *matches = [NSMutableSet set];
    for (PKGroup *group in items) {
        if (![group respondsToSelector:@selector(passes)]) continue;
        NSArray *passes = [group passes];
        if (![passes isKindOfClass:NSArray.class]) continue;
        for (PKPass *pass in passes) {
            if (![pass isKindOfClass:NSClassFromString(@"PKPass")] ||
                ![pass respondsToSelector:@selector(passType)] ||
                ![pass respondsToSelector:@selector(paymentPass)] ||
                ![pass respondsToSelector:@selector(secureElementPass)] ||
                ![pass respondsToSelector:@selector(isExpired)] ||
                ![pass respondsToSelector:@selector(isVoided)] ||
                ![pass respondsToSelector:@selector(localizedName)] ||
                ![pass respondsToSelector:@selector(localizedDescription)] ||
                ![pass respondsToSelector:@selector(organizationName)] ||
                ![pass respondsToSelector:@selector(uniqueID)]) continue;
            // PKPassTypeBarcode = 0; do not select payment, secure element, or ID credential types.
            if (pass.passType != 0 || pass.paymentPass || pass.secureElementPass ||
                [pass isExpired] || [pass isVoided]) continue;
            if (![name isEqualToString:WCPTrim(pass.localizedName)] &&
                ![name isEqualToString:WCPTrim(pass.localizedDescription)]) continue;
            if (org.length && ![org isEqualToString:WCPTrim(pass.organizationName)]) continue;
            NSString *identifier = pass.uniqueID;
            if ([identifier isKindOfClass:NSString.class] && identifier.length) [matches addObject:identifier];
        }
    }
    return matches.count == 1 ? matches.anyObject : nil;
}

%hook PKPassGroupsViewController
- (void)presentDefaultPaymentPassInPaymentPresentationFromButton:(BOOL)fromButton
                                                withAnimated:(BOOL)animated
                                           completionHandler:(id)completion {
    // Non-button presentations (including reader-triggered) remain untouched.
    if (!fromButton || !NSThread.isMainThread ||
        ![self respondsToSelector:@selector(presentPassWithUniqueID:animated:completionHandler:)]) {
        %orig;
        return;
    }
    NSString *identifier = nil;
    @try {
        identifier = WCPFindPass(self, WCPPreferences());
    } @catch (__unused NSException *exception) {
        NSLog(@"[WalletCardPriority] Pass lookup unavailable; using stock Wallet.");
    }
    if (!identifier.length) {
        %orig;
        return;
    }
    // Native Wallet presentation path, with the original completion handler.
    // This does not override authentication or payment configuration.
    NSLog(@"[WalletCardPriority] Requesting preferred non-payment pass.");
    [self presentPassWithUniqueID:identifier animated:animated completionHandler:completion];
}
%end

%ctor {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.PassbookUIService"]) return;
        if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){17,0,0}] ||
             [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){18,0,0}]) return;
        Class cls = NSClassFromString(@"PKPassGroupsViewController");
        SEL original = @selector(presentDefaultPaymentPassInPaymentPresentationFromButton:withAnimated:completionHandler:);
        SEL alternate = @selector(presentPassWithUniqueID:animated:completionHandler:);
        if (!cls || !class_getInstanceMethod(cls, original) || !class_getInstanceMethod(cls, alternate)) {
            NSLog(@"[WalletCardPriority] Expected Wallet methods unavailable.");
            return;
        }
        %init;
    }
}
