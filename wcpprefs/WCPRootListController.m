#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static NSString *const WCPDomain = @"com.ysoojin.walletcardpriority";
@interface NSObject (WCPRespringPrivate)
+ (id)actionWithReason:(NSString *)reason options:(NSUInteger)options targetURL:(NSURL *)url;
+ (id)sharedService;
- (void)sendActions:(NSSet *)actions withResult:(id)result;
@end
@interface WCPRootListController : PSListController
@end

@implementation WCPRootListController
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    CFPreferencesAppSynchronize((__bridge CFStringRef)WCPDomain);
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)WCPDomain));
    if ([key isEqualToString:@"SelectedPass"]) {
        id name = [value isKindOfClass:NSDictionary.class] ? value[@"name"] : nil;
        return [name isKindOfClass:NSString.class] && [name length] ? name : @"미선택";
    }
    return value ?: [specifier propertyForKey:@"default"];
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (![key isEqualToString:@"Enabled"]) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)WCPDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)WCPDomain);
}
- (void)clearSelectedPass {
    CFPreferencesSetAppValue(CFSTR("SelectedPass"), NULL, (__bridge CFStringRef)WCPDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)WCPDomain);
    [self reloadSpecifiers];
}
- (void)respring {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"리스프링" message:@"SpringBoard를 다시 시작하시겠습니까?" preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"리스프링" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)WCPDomain);
        dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY);
        Class actionClass = NSClassFromString(@"SBSRelaunchAction");
        Class serviceClass = NSClassFromString(@"FBSSystemService");
        if ([actionClass respondsToSelector:@selector(actionWithReason:options:targetURL:)] &&
            [serviceClass respondsToSelector:@selector(sharedService)]) {
            id relaunch = [actionClass actionWithReason:@"WalletCardPriority" options:1 targetURL:nil];
            id service = [serviceClass sharedService];
            if (relaunch && [service respondsToSelector:@selector(sendActions:withResult:)]) {
                [service sendActions:[NSSet setWithObject:relaunch] withResult:nil];
                return;
            }
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIAlertController *error = [UIAlertController alertControllerWithTitle:@"리스프링 불가" message:@"이 환경에서 시스템 리스프링 요청을 사용할 수 없습니다." preferredStyle:UIAlertControllerStyleAlert];
            [error addAction:[UIAlertAction actionWithTitle:@"확인" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:error animated:YES completion:nil];
        });
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
@end
