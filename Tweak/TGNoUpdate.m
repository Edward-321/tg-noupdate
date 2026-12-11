//
//  TGNoUpdate.m — Telegram 屏蔽更新弹窗/强制更新页
//  仅供 TrollFools（巨魔注入器）注入 Telegram iOS 使用
//
//  v2：增加全量 VC 记录（TGNUPVerbose），用于定位 Telegram 自绘更新页
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 关键词

static NSArray<NSString *> *TGUpdateKeywords(void) {
    static NSArray *kw = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kw = @[
            // 中文
            @"更新", @"新版本", @"版本过低", @"旧版本", @"升级", @"下载最新版",
            // 英文
            @"update", @"new version", @"outdated", @"old version", @"latest version",
            @"need to update", @"before you can use",
        ];
    });
    return kw;
}

static BOOL TGEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPEnabled"];
    if (v) return [v boolValue];
    return YES;
}

static BOOL TGGenericRule(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPGeneric"];
    if (v) return [v boolValue];
    return YES;
}

// 详细日志：记录所有被 present 的 VC 结构
static BOOL TGVerbose(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPVerbose"];
    if (v) return [v boolValue];
    return NO;
}

#pragma mark - 匹配

static BOOL TGTextLooksLikeUpdate(NSString *text) {
    if (text.length == 0) return NO;
    NSString *t = [text lowercaseString];
    for (NSString *k in TGUpdateKeywords()) {
        if (k.length && [t containsString:k.lowercaseString]) return YES;
    }
    return NO;
}

// 递归收集一棵视图树里的所有文字
static void TGCollectTexts(UIView *view, NSMutableArray<NSString *> *out, NSInteger depth, NSInteger maxDepth) {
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

// 判断一个 VC 是否是「更新页」：标题 / 任意子视图文字 / 类名
static BOOL TGVCIsUpdatePage(UIViewController *vc, NSString **reason) {
    if (!vc || !TGEnabled()) return NO;

    // 1) 系统 UIAlertController
    if ([vc isKindOfClass:[UIAlertController class]]) {
        UIAlertController *ac = (UIAlertController *)vc;
        if (TGTextLooksLikeUpdate(ac.title) || TGTextLooksLikeUpdate(ac.message)) {
            if (reason) *reason = @"UIAlertController title/message";
            return YES;
        }
        for (UIAlertAction *a in ac.actions) {
            if (TGTextLooksLikeUpdate(a.title)) {
                if (reason) *reason = @"UIAlertController action";
                return YES;
            }
        }
        return NO;
    }

    // 2) VC 自身标题
    if (TGTextLooksLikeUpdate(vc.title)) {
        if (reason) *reason = @"vc.title";
        return YES;
    }

    // 3) 关键：扫描视图树文字（Telegram 自绘更新页走这里）
    //    只有视图已经加载过才有 subviews，所以对未加载的尝试 loadViewIfNeeded
    if (TGGenericRule()) {
        [vc loadViewIfNeeded];
        NSMutableArray *texts = [NSMutableArray new];
        TGCollectTexts(vc.view, texts, 0, 12);
        for (NSString *t in texts) {
            if (TGTextLooksLikeUpdate(t)) {
                if (reason) *reason = [NSString stringWithFormat:@"subview text: %@", t];
                return YES;
            }
        }
    }

    return NO;
}

#pragma mark - Hook

static void (*orig_present)(id, SEL, UIViewController *, BOOL, void (^)(void));

static void hook_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, void (^completion)(void)) {
    if (TGVerbose()) {
        NSMutableArray *texts = [NSMutableArray new];
        [vc loadViewIfNeeded];
        TGCollectTexts(vc.view, texts, 0, 12);
        NSLog(@"[TGNUP] present %@ | title=%@ | texts=%@",
              NSStringFromClass([vc class]), vc.title, texts);
    }

    NSString *reason = nil;
    if (TGVCIsUpdatePage(vc, &reason)) {
        NSLog(@"[TGNUP] ❌ BLOCKED update page (%@) class=%@", reason, NSStringFromClass([vc class]));
        if (completion) completion();
        return;
    }
    orig_present(self, _cmd, vc, animated, completion);
}

// 兜底：UIAlertView
static void (*orig_alertShow)(id, SEL);
static void hook_alertShow(id self, SEL _cmd) {
    UIAlertView *av = (UIAlertView *)self;
    if (TGTextLooksLikeUpdate(av.title) || TGTextLooksLikeUpdate(av.message)) {
        NSLog(@"[TGNUP] ❌ BLOCKED UIAlertView: %@", av.title);
        return;
    }
    orig_alertShow(self, _cmd);
}

#pragma mark - 入口

__attribute__((constructor)) static void TGNoUpdateInit(void) {
    @autoreleasepool {
        Class vcCls = [UIViewController class];
        Method m1 = class_getInstanceMethod(vcCls, @selector(presentViewController:animated:completion:));
        if (m1) {
            orig_present = (void *)method_getImplementation(m1);
            method_setImplementation(m1, (IMP)hook_present);
            NSLog(@"[TGNUP] hooked presentViewController ✓");
        }

        Class avCls = NSClassFromString(@"UIAlertView");
        if (avCls) {
            Method m2 = class_getInstanceMethod(avCls, @selector(show));
            if (m2) {
                orig_alertShow = (void *)method_getImplementation(m2);
                method_setImplementation(m2, (IMP)hook_alertShow);
                NSLog(@"[TGNUP] hooked UIAlertView ✓");
            }
        }

        NSLog(@"[TGNUP] loaded v2 (enabled=%d generic=%d verbose=%d)",
              TGEnabled(), TGGenericRule(), TGVerbose());
    }
}
