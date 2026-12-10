# TGNoUpdate — Telegram 屏蔽更新弹窗补丁（巨魔注入器 / TrollFools 注入）

只做一件事：**拦截 Telegram 的"更新 / Update"弹窗，不弹出来**。
不修改任何业务逻辑，卸载注入即完全还原。

## 原理

注入一个 dylib 到 Telegram，dylib 启动时 hook：

1. `-[UIViewController presentViewController:animated:completion:]`
   —— 弹出的 VC 是 `UIAlertController` 且标题/正文/按钮命中更新关键词 → 直接吞掉不展示；
2. Telegram 自研弹窗（Display 框架，非系统 UIAlertController）—— 标题命中关键词同样拦截；
3. 兜底 hook 老组件 `-[UIAlertView show]`。

## 获取 dylib

每次提交源码，Actions 会自动用 iPhoneOS SDK 编译 arm64 dylib，并上传到本仓库 **Releases → latest**。直接下载即可。

本地编译（有 Mac）：`./build.sh`

## TrollFools 注入步骤

1. 手机需已装 **巨魔（TrollStore）**，并装好 **TrollFools（巨魔注入器）**。
2. 打开 TrollFools → 选中 **Telegram**。
3. 点 **注入** → 从"文件"里选中 `TGNoUpdate.dylib`。
4. 等待完成（TrollFools 会自动把 dylib 嵌入 App 并重签）。
5. 从主屏幕重新打开 Telegram —— 更新弹窗直接不再出现。

## 卸载 / 还原

TrollFools 里选 Telegram → **移除注入**，App 恢复原样。

## 高级开关（可选）

dylib 读取 Telegram 自己沙盒里的 NSUserDefaults：

| key | 默认 | 作用 |
|---|---|---|
| `TGNUPEnabled` | YES | 总开关，设 NO 即全部放行 |
| `TGNUPGeneric` | YES | 是否拦截"非系统弹窗但标题命中"的 VC（Telegram 自研弹窗） |

## 说明

- 只拦**弹窗**，不改版本号、不阻止 App Store 侧的更新机制；若 Telegram 换成全屏强制更新页，需补充关键词或换 hook 点。
- Telegram 版本大更新后若 hook 失效，重新注入最新 dylib 即可。
