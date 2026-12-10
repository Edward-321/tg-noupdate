//
//  TGNoUpdate.m — Telegram 屏蔽更新弹窗补丁
//  仅供 TrollFools（巨魔注入器）注入 Telegram iOS 使用
//  功能：拦截并跳过所有"更新 / Update"类弹窗的展示
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 关键词（可自行增删后重新编译）

static NSArray<NSString *> *TGUpdateKeywords(void) {
    static NSArray *kw = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kw = @[
            // 中文
            @"更新", @"新版本", @"版本过低", @"旧版本", @"升级", @"下载最新版",
            // 英文
            @"update", @"new version", @"outdated", @"old version", @"latest version",
        ];
    });
    return kw;
}

// 开关：读取 Telegram 沙盒 NSUserDefaults，默认开启
static BOOL TGEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPEnabled"];
    if (v) return [v boolValue];
    return YES;
}

// 泛化规则：非 UIAlertController 但标题命中关键词的 VC 也拦（覆盖 Telegram 自研 AlertController）
static BOOL TGGenericRule(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"TGNUPGeneric"];
    if (v) return [v boolValue];
    return YES;
}

#pragma mark - 匹配逻辑

static BOOL TGTextLooksLikeUpdate(NSString *text) {
    if (text.length == 0) return NO;
    NSString *t = [text lowercaseString];
    for (NSString *k in TGUpdateKeywords()) {
        if (k.length && [t containsString:k.lowercaseString]) return YES;
    }
    return NO;
}

static BOOL TGVCIsUpdateAlert(UIViewController *vc) {
    if (!vc || !TGEnabled()) return NO;

    // 1) 系统 UIAlertController：标题 / 正文 / 任一按钮命中都算
    if ([vc isKindOfClass:[UIAlertController class]]) {
        UIAlertController *ac = (UIAlertController *)vc;
        if (TGTextLooksLikeUpdate(ac.title)) return YES;
        if (TGTextLooksLikeUpdate(ac.message)) return YES;
        for (UIAlertAction *action in ac.actions) {
            if (TGTextLooksLikeUpdate(action.title)) return YES;
        }
        return NO;
    }

    // 2) Telegram 自研弹窗（Display 框架的 AlertController 等）：标题命中即拦
    if (TGGenericRule()) {
        BOOL titleHit = TGTextLooksLikeUpdate(vc.title);
        if (titleHit) return YES;
    }
    return NO;
}

#pragma mark - Hook

// UIViewController presentViewController:animated:completion:
static void (*orig_present)(id, SEL, UIViewController *, BOOL, void (^)(void));
static void hook_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, void (^completion)(void)) {
    if (TGVCIsUpdateAlert(vc)) {
        NSLog(@"[TGNoUpdate] 已拦截更新弹窗：%@ (%@)", vc.title, NSStringFromClass([vc class]));
        if (completion) completion();
        return; // 直接吞掉，不展示
    }
    orig_present(self, _cmd, vc, animated, completion);
}

// UIAlertView show（兜底，老版本组件）
static void (*orig_alertShow)(id, SEL);
static void hook_alertShow(id self, SEL _cmd) {
    UIAlertView *av = (UIAlertView *)self;
    if (TGEnabled() &&
        (TGTextLooksLikeUpdate(av.title) || TGTextLooksLikeUpdate(av.message))) {
        NSLog(@"[TGNoUpdate] 已拦截 UIAlertView 更新弹窗：%@", av.title);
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
            NSLog(@"[TGNoUpdate] hooked presentViewController ✓");
        }

        Class avCls = NSClassFromString(@"UIAlertView");
        if (avCls) {
            Method m2 = class_getInstanceMethod(avCls, @selector(show));
            if (m2) {
                orig_alertShow = (void *)method_getImplementation(m2);
                method_setImplementation(m2, (IMP)hook_alertShow);
                NSLog(@"[TGNoUpdate] hooked UIAlertView show ✓");
            }
        }

        NSLog(@"[TGNoUpdate] TGNoUpdate loaded (generic=%d)", TGGenericRule());
    }
}
