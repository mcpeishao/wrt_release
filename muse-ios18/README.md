# Muse iOS 18 套壳（WKWebView）

打开 https://muse.ai 网页版的套壳，deployment target iOS 18.0。
不是官方 App，不能绕过官方 App 在 iOS 18.0.1 的登录拦截；网页版能不能登录以 muse.ai 实际为准。

## 功能
- 登录 Cookie 持久化（WKWebsiteDataStore.default，杀 App 不掉登录）
- 文件上传（系统选择器）、下载转存 App 文档目录
- 边缘滑动返回/前进、下拉刷新、底部工具栏（返回/前进/刷新/主页）
- 外链跳系统浏览器，登录域名留在套壳内

## 自签安装（需要电脑）
1. Mac 装 Xcode，打开 MuseWeb.xcodeproj
2. Signing & Capabilities 选自己的 Apple ID（免费证书 7 天过期，付费开发者 1 年）
3. 改 Bundle Identifier 为自己唯一的，如 com.你的名字.museweb
4. 连 iPhone（iOS 18.0+），选真机 Run；首次在 设置→通用→VPN与设备管理 里信任证书
没 Mac 也可用 AltStore / SideStore 在 Windows 上自签 IPA（需先用 Xcode 或云编译出 IPA），同样 7 天续签。

## 免签先试
先装 Muse-iOS18.mobileconfig（描述文件网页剪辑），主屏幕全屏打开 muse.ai，不用电脑、不用证书。
设置→通用→VPN与设备管理→安装描述文件。删图标：长按移除，或删描述文件。
