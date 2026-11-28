# DouyinBlur — 抖音后台模糊

切到后台 / 进多任务时，把抖音画面按你设定的强度做高斯模糊，App Switcher 缩略图里看不穿内容。
开关和强度滑杆直接长在**抖音设置页最下面那一组**里。

---

## 一、它到底怎么工作

| 时机 | 发生什么 |
|---|---|
| `applicationWillResignActive` | iOS 还没抓缩略图。此刻把 keyWindow 截图 → `CIGaussianBlur(半径)` → 塞进 `windowLevel = Alert + 1000` 的顶层 window |
| 系统抓快照 | 抓到的是已经糊掉的那张，多任务里就是一片雾 |
| `applicationDidBecomeActive` | 移除遮盖 window，前台恢复原样 |

不改抖音自己的视图，不侵入播放器，不用强度不可调的 `UIVisualEffectView`。
半径 0–40 实时生效，默认 12。

## 二、文件

| 文件 | 作用 |
|---|---|
| `YGMain.m` | 入口。**不用 Logos**，纯 `method_setImplementation` + `__attribute__((constructor))`，零 substrate 依赖 |
| `YGBlurManager.h/.m` | 截图 + CoreImage 高斯模糊 + 顶层遮盖 window + 配置读写 |
| `YGSettingsInjector.h/.m` | 运行时识别抖音设置页，把 `dataSource`/`delegate` 换成中转对象，插两行 UI |
| `DouyinBlur.plist` | 只注入抖音（`com.ss.iphone.ugc.Aweme`） |
| `build.sh` | 一条命令：编 dylib → 签名 → 打 deb |
| `tools/mkdeb.py` | 纯 Python 的 deb 打包器，不依赖 `dpkg-deb` / `ar` / `tar` |
| `Makefile` / `control` | 有 Theos 的人可以直接 `make package` |
| `.github/workflows/build.yml` | 推到 GitHub 就自动编出 dylib + deb |

## 三、打包（重点）

### 路线 1：macOS 一条命令

```bash
./build.sh              # → dist/DouyinBlur.dylib + dist/com.yg.douyinblur_1.0.0_iphoneos-arm64.deb
./build.sh --rootless   # 无根越狱布局 /var/jb/usr/lib/TweakInject
VERSION=1.0.1 ./build.sh
```

脚本自动挑编译链：`xcrun` → `zig` → `THEOS`，然后 `ldid -S`（没有就 `codesign -f -s -`），
最后调 `tools/mkdeb.py` 出 deb，并自己把包体目录打出来自检。

### 路线 2：没有 Mac —— GitHub Actions 代编

把目录推到一个 repo，Actions 会自动跑两个 job：

- `dylib-and-deb` — macOS runner 上用 `xcrun` 编，1 分钟左右，产物 `DouyinBlur-dylib-deb`
- `theos` — 装 Theos 跑 `make package`，产物 `DouyinBlur-theos-deb`

在 Actions 页面下载 artifact 就是成品包，手机上直接装。

### 路线 3：Linux / WSL + Theos

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/theos/theos/master/bin/install-theos)
export THEOS=$HOME/theos
./build.sh          # 走 make package 分支
# 或直接 make package && make install THEOS_DEVICE_IP=<手机IP>
```

### 路线 4：不越狱（TrollStore / TrollFools）

`./build.sh` 出来 `dist/DouyinBlur.dylib`，用 TrollFools 注入到**已解密**的抖音 IPA。
因为 `YGMain.m` 没用 Logos，靠 ElleKit 的 `%ctor` 也无所谓，构造函数直接生效，不会缺符号。

### 装到设备

```bash
scp dist/*.deb root@<手机IP>:/var/mobile/
ssh root@<手机IP> 'dpkg -i /var/mobile/com.yg.douyinblur_*.deb && killall -9 Aweme'
```

## 四、用起来

1. 抖音 → 我 → 右上角 ≡ → 设置
2. 滑到最底部，多出一组 **「后台模糊 · YG」**
   - `后台模糊`：开关
   - `模糊强度`：0–40 滑杆，右边数字实时显示
3. 调完立即生效，不用重启。按 Home / 上滑进多任务看效果。

配置存在 `com.yg.douyinblur` 域，以后加 PreferenceLoader 面板不用改代码。

## 五、已经埋好的坑

| 坑 | 处理 |
|---|---|
| `drawViewHierarchyInRect:` 对视频层画黑 | 失败退 `layer renderInContext:` |
| 模糊四边发黑 | `imageByClampingToExtent` 先延展再裁回 |
| 截图慢 | 渲染 scale 固定 1.0，复用同一个 `CIContext` |
| `layoutSubviews` 里 `reloadData` 崩 | 推到下一个 runloop + `performWithoutAnimation` |
| 中转对象被 weak 释放 | `objc_setAssociatedObject` 强挂在 tableView 上 |
| 插组错位 | 我们的组永远在最后一组，原始下标 0..N-1 一个不动 |
| 表格编辑回调越界 | `canEditRow` / `willSelect` / `willDisplay` 显式拦自己的组 |
| 抖音类名混淆 | 不 hook 固定类名，标题 + 类名双保险运行时嗅探 |
| App 重装后设置项没了 | 表格 layout 时重新嗅探，不缓存"失败"结论除非标题已就绪 |

## 六、还想加

- iOS「设置」里也放一份 → 加 PreferenceLoader bundle，读写同一个 `com.yg.douyinblur` 域
- 切后台顺便静音 → `handleWillResignActive:` 里加一句 `AVAudioSession`
- 滑杆松手预览 → `[[YGBlurManager shared] showBlurCover]`，1.2 秒后 `hideBlurCover`
