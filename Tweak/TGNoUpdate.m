//
//  TGNoUpdate.m — Telegram 屏蔽更新弹窗 / 强制更新页
//  仅供 TrollFools（巨魔注入器）注入 Telegram iOS 使用
//
//  v4 策略（三重）：
//    A. 伪造版本号：hook NSBundle objectForInfoDictionaryKey: / infoDictionary
//       → Telegram 以为自己是 99.9.9，永远不会判定"需要更新"
//    B. 页面拦截：present / setRootViewController 时按类名+文字拦截
//    C. 诊断：发现疑似更新页时，把真实类名与文字显示在弹窗里（方便反馈）
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 日志

static void TGLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[TGNUP] %@", msg);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    for (NSString *p in @[@"/var/mobile/Documents/TGNUP.log", @"/tmp/TGNUP.log"]) {
        FILE *f = fopen(p.UTF8String, "a");
        if (f) { fprintf(f, "%s", line.UTF8String); fclose(f); }
    }
}

#pragma mark - 配置

static BOOL TGBool(NSString *k, BOOL d) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:k];
    return v ? [v boolValue] : d;
}
static BOOL TGEnabled(void)     { return TGBool(@"TGNUPEnabled", YES); }
static BOOL TGSpoof(void)       { return TGBool(@"TGNUPSpoof", YES); }
static BOOL TGDiag(void)        { return TGBool(@"TGNUPDiag", YES); }   // 诊断弹窗，默认开

static NSString *TGFakeShort(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPSpoofVersion"];
    return ([v isKindOfClass:[NSString class]] && [v length]) ? v : @"99.9.9";
}
static NSString *TGFakeBuild(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPSpoofBuild"];
    return ([v isKindOfClass:[NSString class]] && [v length]) ? v : @"999999";
}

#pragma mark - 关键词

static NSArray<NSString *> *TGKeys(void) {
    static NSArray *kw = nil; static dispatch_once_t once;
    dispatch_once(&once, ^{
        kw = @[@"更新", @"新版本", @"版本过低", @"旧版本", @"升级", @"下载最新版",
               @"update", @"new version", @"outdated", @"old version", @"latest version",
               @"need to update", @"before you can use", @"must be updated",
               @"too old", @"unsupported version"];
    });
    return kw;
}
static BOOL TGIsUpdateText(NSString *t) {
    if (t.length == 0) return NO;
    NSString *s = [t lowercaseString];
    for (NSString *k in TGKeys()) if ([s containsString:k.lowercaseString]) return YES;
    return NO;
}

#pragma mark - 视图树文字

static void TGCollect(UIView *v, NSMutableArray *out, NSInteger d, NSInteger md) {
    if (!v || d > md) return;
    if ([v isKindOfClass:[UILabel class]])      { NSString *t=((UILabel*)v).text;  if(t.length)[out addObject:t]; }
    if ([v isKindOfClass:[UITextView class]])   { NSString *t=((UITextView*)v).text; if(t.length)[out addObject:t]; }
    if ([v isKindOfClass:[UIButton class]])     { NSString *t=[((UIButton*)v) titleForState:UIControlStateNormal]; if(t.length)[out addObject:t]; }
    for (UIView *s in v.subviews) TGCollect(s, out, d+1, md);
}

#pragma mark - 诊断弹窗

static BOOL gDiagShown = NO;
static void TGShowDiag(NSString *cls, NSArray *texts) {
    if (!TGDiag() || gDiagShown) return;
    gDiagShown = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = nil;
        for (UIWindow *w in [UIApplication sharedApplication].windows)
            if (w.isKeyWindow) { win = w; break; }
        UIViewController *top = win.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;

        NSString *msg = [NSString stringWithFormat:@"class=%@\ntexts=%@", cls,
                         [texts componentsJoinedByString:@" | "]];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"TGNUP 诊断"
                                    message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [top presentViewController:ac animated:YES completion:nil];
        TGLog(@"DIAG shown: %@", msg);
    });
}

#pragma mark - Hook: 版本伪造（关键）

static id (*orig_objForInfoKey)(id, SEL, NSString *);
static id hook_objForInfoKey(id self, SEL _cmd, NSString *key) {
    if (TGEnabled() && TGSpoof()) {
        if ([key isEqualToString:@"CFBundleShortVersionString"]) {
            TGLog(@"spoof objectForInfoDictionaryKey:ShortVersion -> %@", TGFakeShort());
            return TGFakeShort();
        }
        if ([key isEqualToString:@"CFBundleVersion"]) {
            TGLog(@"spoof objectForInfoDictionaryKey:Version -> %@", TGFakeBuild());
            return TGFakeBuild();
        }
    }
    return orig_objForInfoKey(self, _cmd, key);
}

static NSDictionary *(*orig_infoDict)(id, SEL);
static NSDictionary *hook_infoDict(id self, SEL _cmd) {
    NSDictionary *d = orig_infoDict(self, _cmd);
    if (TGEnabled() && TGSpoof() && [d isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *m = [d mutableCopy];
        m[@"CFBundleShortVersionString"] = TGFakeShort();
        m[@"CFBundleVersion"] = TGFakeBuild();
        return m;
    }
    return d;
}

// NSProcessInfo 的 OS 版本字符串（Telegram 也用于特征判断）
static NSString *(*orig_osVer)(id, SEL);
static NSString *hook_osVer(id self, SEL _cmd) {
    return orig_osVer(self, _cmd);
}

#pragma mark - Hook: 页面拦截

static void (*orig_present)(id, SEL, UIViewController *, BOOL, void (^)(void));

static BOOL TGIsUpdateVC(UIViewController *vc, NSString **why) {
    NSString *cls = NSStringFromClass([vc class]);
    NSString *lc = cls.lowercaseString;

    // 类名启发
    if ([lc containsString:@"update"] &&
        ([lc containsString:@"app"] || [lc containsString:@"require"] ||
         [lc containsString:@"force"] || [lc containsString:@"screen"])) {
        if (why) *why = [NSString stringWithFormat:@"classname:%@", cls];
        return YES;
    }
    // 标题
    if (TGIsUpdateText(vc.title)) { if (why) *why = @"title"; return YES; }
    // 视图树文字
    [vc loadViewIfNeeded];
    NSMutableArray *ts = [NSMutableArray new];
    TGCollect(vc.view, ts, 0, 12);
    for (NSString *t in ts) {
        if (TGIsUpdateText(t)) {
            if (why) *why = [NSString stringWithFormat:@"text:%@", t];
            return YES;
        }
    }
    return NO;
}

static void hook_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, void (^completion)(void)) {
    NSString *why = nil;
    if (TGEnabled() && TGIsUpdateVC(vc, &why)) {
        NSMutableArray *ts = [NSMutableArray new];
        [vc loadViewIfNeeded];
        TGCollect(vc.view, ts, 0, 12);
        TGLog(@"❌ BLOCKED present (%@) class=%@", why, NSStringFromClass([vc class]));
        TGShowDiag(NSStringFromClass([vc class]), ts);
        if (completion) completion();
        return;
    }
    orig_present(self, _cmd, vc, animated, completion);
}

// setRootViewController 也拦（很多强制页是直接换 root）
static void (*orig_setRoot)(id, SEL, UIViewController *);
static void hook_setRoot(id self, SEL _cmd, UIViewController *vc) {
    NSString *why = nil;
    if (TGEnabled() && vc && TGIsUpdateVC(vc, &why)) {
        NSMutableArray *ts = [NSMutableArray new];
        [vc loadViewIfNeeded];
        TGCollect(vc.view, ts, 0, 12);
        TGLog(@"❌ BLOCKED setRootViewController (%@) class=%@", why, NSStringFromClass([vc class]));
        TGShowDiag(NSStringFromClass([vc class]), ts);
        return;   // 保留原 root，不切换
    }
    orig_setRoot(self, _cmd, vc);
}

#pragma mark - 入口

__attribute__((constructor)) static void TGInit(void) {
    @autoreleasepool {
        TGLog(@"=== TGNoUpdate v4 loaded === home=%@", NSHomeDirectory());

        Method m;
        m = class_getInstanceMethod([NSBundle class], @selector(objectForInfoDictionaryKey:));
        if (m) { orig_objForInfoKey=(void*)method_getImplementation(m);
                 method_setImplementation(m,(IMP)hook_objForInfoKey); TGLog(@"✓ hook objectForInfoDictionaryKey:"); }

        m = class_getInstanceMethod([NSBundle class], @selector(infoDictionary));
        if (m) { orig_infoDict=(void*)method_getImplementation(m);
                 method_setImplementation(m,(IMP)hook_infoDict); TGLog(@"✓ hook infoDictionary"); }

        m = class_getInstanceMethod([NSProcessInfo class], @selector(operatingSystemVersionString));
        if (m) { orig_osVer=(void*)method_getImplementation(m);
                 method_setImplementation(m,(IMP)hook_osVer); TGLog(@"✓ hook operatingSystemVersionString"); }

        m = class_getInstanceMethod([UIViewController class], @selector(presentViewController:animated:completion:));
        if (m) { orig_present=(void*)method_getImplementation(m);
                 method_setImplementation(m,(IMP)hook_present); TGLog(@"✓ hook presentViewController"); }

        m = class_getInstanceMethod([UIWindow class], @selector(setRootViewController:));
        if (m) { orig_setRoot=(void*)method_getImplementation(m);
                 method_setImplementation(m,(IMP)hook_setRoot); TGLog(@"✓ hook setRootViewController"); }

        TGLog(@"config enabled=%d spoof=%d diag=%d fake=%@/%@",
              TGEnabled(), TGSpoof(), TGDiag(), TGFakeShort(), TGFakeBuild());
    }
}
