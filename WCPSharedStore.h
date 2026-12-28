#pragma once
#import <Foundation/Foundation.h>
#import <roothide.h>

// RootHide's jailbreak-private /var directory is shared by the participating
// tweaks. Only non-payment pass selection and toggle/status data live here.
static inline NSString *WCPStoreDirectory(void) {
    return jbroot(@"/var/mobile/Library/WalletCardPriority");
}
static inline NSString *WCPStorePath(NSString *key) {
    return [WCPStoreDirectory() stringByAppendingPathComponent:[key stringByAppendingString:@".plist"]];
}
static inline NSDictionary *WCPStoreRead(NSString *key) {
    NSString *path = WCPStorePath(key);
    if (!path.length) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    id value = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static inline BOOL WCPStoreWrite(NSString *key, NSDictionary *record) {
    NSString *dir = WCPStoreDirectory();
    if (!dir.length) return NO;
    NSError *error = nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                         attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
        NSLog(@"[WalletCardPriority] Shared directory unavailable (code %ld).", (long)error.code);
        return NO;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    if (!data || ![data writeToFile:WCPStorePath(key) options:NSDataWritingAtomic error:&error]) {
        NSLog(@"[WalletCardPriority] Shared write failed (code %ld).", (long)error.code);
        return NO;
    }
    return [record isEqualToDictionary:WCPStoreRead(key)];
}
static inline BOOL WCPStoreEnabled(void) {
    id enabled = WCPStoreRead(@"enabled")[@"value"];
    return [enabled respondsToSelector:@selector(boolValue)] && [enabled boolValue];
}
static inline BOOL WCPStoreSetEnabled(BOOL enabled) {
    return WCPStoreWrite(@"enabled", @{@"value": @(enabled)});
}
static inline NSDictionary *WCPStoreSelection(void) {
    return WCPStoreRead(@"selection");
}
static inline BOOL WCPStoreSetSelection(NSDictionary *selection) {
    return WCPStoreWrite(@"selection", selection ?: @{});
}
static inline void WCPStoreStatus(NSString *status) {
    WCPStoreWrite(@"popup-status", @{@"status":status, @"date":[NSDate date]});
}
