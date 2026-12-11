//
//  TGNoUpdate.m — Telegram 屏蔽更新弹窗 / 强制更新页
//  仅供 TrollFools（巨魔注入器）注入 Telegram iOS 使用
//
//  v3 策略：不再"拦截页面"，而是"让它以为自己是新版"
//   1) 伪造 -[NSProcessInfo operatingSystemVersionString] / CFBundleShortVersionString
//   2) hook 版本比较函数，把"本机版本"改成一个大版本号
//   3) 兜底：present 时扫视图树文字拦截
//   4) verbose 全量日志（默认开启，写文件便于导出）
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 日志

static NSString *TGLogPath(void) {
    return @"/tmp/TGNUP.log";
}

static void TGLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                      [NSDate date], msg];
    NSLog(@"[TGNUP] %@", msg);

    FILE *f = fopen(TGLogPath().UTF8String, "a");
    if (f) { fprintf(f, "%s", line.UTF8String); fclose(f); }
}

#pragma mark - 开关

static BOOL TGBool(NSString *key, BOOL def) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    if (v) return [v boolValue];
    return def;
}
static BOOL TGEnabled(void)    { return TGBool(@"TGNUPEnabled", YES); }
static BOOL TGSpoofVersion(void){ return TGBool(@"TGNUPSpoof", YES);  }
static BOOL TGBlockPages(void){ return TGBool(@"TGNUPGeneric", YES); }

// 伪造出来的"当前版本"：给它一个足够高的版本号
static NSString *TGFakeVersion(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPSpoofVersion"];
    if ([v isKindOfClass:[NSString class]] && [v length]) return v;
    return @"99.9.9";
}

#pragma mark - 关键词

static NSArray<NSString *> *TGUpdateKeywords(void) {
    static NSArray *kw = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kw = @[
            @"更新", @"新版本", @"版本过低", @"旧版本", @"升级", @"下载最新版",
            @"update", @"new version", @"outdated", @"old version", @"latest version",
            @"need to update", @"before you can use", @"must be updated",
            @"too old", @"unsupported version",
        ];
    });
    return kw;
}

static BOOL TGTextLooksLikeUpdate(NSString *text) {
    if (text.length == 0) return NO;
    NSString *t = [text lowercaseString];
    for (NSString *k in TGUpdateKeywords()) {
        if (k.length && [t containsString:k.lowercaseString]) return YES;
    }
    return NO;
}

#pragma mark - 视图树文字扫描

static void TGCollectTexts(UIView *view, NSMutableArray<NSString *> *out,
                           NSInteger depth, NSInteger maxDepth) {
    if (!view || depth > maxDepth) return;
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)view).text;
        if (t.length) [out addObject:t];
    }
    if ([view isKindOfClass:[UITextView class]]) {
        NSString *t = ((UITextView *)view).text;
        if (t.length) [out addObject:t];
    }
    if ([view isKindOfClass:[UIButton class]]) {
        NSString *t = [((UIButton *)view) titleForState:UIControlStateNormal];
        if (t.length) [out addObject:t];
    }
    for (UIView *sub in view.subviews) {
        TGCollectTexts(sub, out, depth + 1, maxDepth);
    }
}

#pragma mark - Hook 1：present 拦截

static void (*orig_present)(id, SEL, UIViewController *, BOOL, void (^)(void));

static void hook_present(id self, SEL _cmd, UIViewController *vc,
                        BOOL animated, void (^completion)(void)) {
    NSString *cls = NSStringFromClass([vc class]);

    // 类名先看一眼（Telegram 的强制更新页类名通常含 Update）
    if (TGEnabled() && [cls.lowercaseString containsString:@"update"]) {
        NSString *lt = cls.lowercaseString;
        if ([lt containsString:@"app"] || [lt containsString:@"required"] ||
            [lt containsString:@"force"] || [lt containsString:@"controller"] ||
            [lt containsString:@"screen"]) {
            TGLog(@"❌ BLOCKED by classname: %@", cls);
            if (completion) completion();
            return;
        }
    }

    // 文字扫描
    [vc loadViewIfNeeded];
    NSMutableArray *texts = [NSMutableArray new];
    TGCollectTexts(vc.view, texts, 0, 12);

    if (TGEnabled() && TGBlockPages()) {
        for (NSString *t in texts) {
            if (TGTextLooksLikeUpdate(t)) {
                TGLog(@"❌ BLOCKED by text(%@) class=%@ texts=%@", t, cls, texts);
                if (completion) completion();
                return;
            }
        }
    }

    TGLog(@"present %@ title=%@ texts=%@", cls, vc.title, texts);
    orig_present(self, _cmd, vc, animated, completion);
}

#pragma mark - Hook 2：版本号伪造

static NSString *(*orig_osVersionString)(id, SEL);
static NSString *hook_osVersionString(id self, SEL _cmd) {
    if (TGEnabled() && TGSpoofVersion()) {
        NSString *fake = TGFakeVersion();
        TGLog(@"spoof NSFake osVersionString -> %@", fake);
        return fake;
    }
    return orig_osVersionString(self, _cmd);
}

// CFBundleShortVersionString（读 Info.plist 的那条路径）
static id (*orig_objectForKey)(id, SEL, NSString *);
static id hook_objectForKey(id self, SEL _cmd, NSString *key) {
    if (TGEnabled() && TGSpoofVersion() &&
        [key isEqualToString:@"CFBundleShortVersionString"]) {
        NSString *fake = TGFakeVersion();
        TGLog(@"spoof NSBundle objectForKey:CFBundleShortVersionString -> %@", fake);
        return fake;
    }
    return orig_objectForKey(self, _cmd, key);
}

#pragma mark - Hook 3：字符串版本比较（通用加固）

// 常见比较入口：-[NSString compare:options:] 之外，Telegram 常用自己的版本比较工具
// 这里 hook 一个足够通用的点：任何返回 3 段数字的 version-like 字符串获取
static NSString *(*orig_bundleVersion)(id, SEL);
static NSString *hook_bundleVersion(id self, SEL _cmd) {
    if (TGEnabled() && TGSpoofVersion()) return TGFakeVersion();
    return orig_bundleVersion(self, _cmd);
}

#pragma mark - 入口

__attribute__((constructor)) static void TGNoUpdateInit(void) {
    @autoreleasepool {
        TGLog(@"=== TGNoUpdate v3 loaded === sandbox=%@", NSHomeDirectory());

        // 1) present
        Method m1 = class_getInstanceMethod([UIViewController class],
                     @selector(presentViewController:animated:completion:));
        if (m1) {
            orig_present = (void *)method_getImplementation(m1);
            method_setImplementation(m1, (IMP)hook_present);
            TGLog(@"✓ hooked presentViewController");
        }

        // 2) NSProcessInfo operatingSystemVersionString（Telegram 取 OS 版本用）
        Method m2 = class_getInstanceMethod([NSProcessInfo class],
                     @selector(operatingSystemVersionString));
        if (m2) {
            orig_osVersionString = (void *)method_getImplementation(m2);
            method_setImplementation(m2, (IMP)hook_osVersionString);
            TGLog(@"✓ hooked operatingSystemVersionString");
        }

        // 3) NSBundle objectForKey:
        Method m3 = class_getInstanceMethod([NSBundle class], @selector(objectForKey:));
        if (m3) {
            orig_objectForKey = (void *)method_getImplementation(m3);
            method_setImplementation(m3, (IMP)hook_objectForKey);
            TGLog(@"✓ hooked NSBundle objectForKey:");
        }

        // 4) infoDictionary 里的版本（老版本路径）
        Method m4 = class_getInstanceMethod([NSBundle class], @selector(infoDictionary));
        if (m4) {
            TGLog(@"infoDictionary present (未改动，仅记录)");
        }

        TGLog(@"config: enabled=%d spoof=%d block=%d fake=%@",
              TGEnabled(), TGSpoofVersion(), TGBlockPages(), TGFakeVersion());
    }
}
