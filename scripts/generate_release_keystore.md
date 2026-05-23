# 生成 Android 正式签名 keystore

> ⚠️ 这个 keystore 是 Play Store 上 `com.erotouch.omao` 的"身份证"。一旦丢失或换了
> 新 keystore：所有现有用户的 app 升级会失败（INSTALL_FAILED_UPDATE_INCOMPATIBLE），
> 必须卸载重装；本地数据全部丢失（drift db、登录态、Unity PlayerPrefs）。**生成后立即
> 把 jks 文件、密码、别名密码备份到至少两个安全位置**（比如 1Password + 加密硬盘）。

## 1. 一行 keytool 命令

在仓库根目录执行：

```bash
keytool -genkeypair -v \
  -keystore android/app/omao-release.jks \
  -alias omao \
  -keyalg RSA -keysize 2048 \
  -validity 36500 \
  -dname "CN=Shanghai Elotouch Technology Co. Ltd, OU=OMAO, O=Shanghai Elotouch, L=Shanghai, ST=Shanghai, C=CN"
```

中途会问两次密码——一次是 keystore 密码，一次是 alias 密码（建议设成同一个）。

参数说明：
- `-keystore android/app/omao-release.jks`：写到 `android/app/` 下；`.gitignore` 已忽略 `*.jks`
- `-alias omao`：跟 `key.properties.template` 里的 `keyAlias=omao` 对应
- `-validity 36500`：100 年有效期（Google Play 要求至少到 2033/10）
- `-dname`：证书的所有者信息，可以按需调整

## 2. 配置 key.properties

```bash
cp android/key.properties.template android/key.properties
# 编辑 android/key.properties 填入刚才设置的 storePassword / keyPassword
```

四个字段：
- `storeFile=app/omao-release.jks`（相对 android/）
- `storePassword=...`
- `keyAlias=omao`
- `keyPassword=...`

## 3. 验证签名是否生效

```bash
bash scripts/build_apk.sh
# 然后:
$ANDROID_HOME/build-tools/<version>/apksigner verify --print-certs \
  build/app/outputs/flutter-apk/app-release.apk
```

正常输出里 `Signer #1 certificate DN` 应该是你 `-dname` 里的 CN，**不再是** "C=US, O=Android, CN=Android Debug"。

## 4. 备份 checklist

- [ ] `android/app/omao-release.jks` —— 主备份位置（公司密码管理器 / 加密 USB）
- [ ] `android/app/omao-release.jks` —— 副备份位置（云盘私密文件夹）
- [ ] keystore 密码 —— 至少存两个地方
- [ ] alias 密码 —— 至少存两个地方
- [ ] `android/key.properties` —— **不要**进 git，但本地或 CI 机器需要

## 5. 切换正式签名后的连带影响

- **已经装 debug 签名版本的用户**全部需要卸载旧版才能装新版（签名不一致 Android 会拒绝 update install）
- 本地数据会丢；用户登录态、剧情进度本地缓存、波形配置等都要重新生成
- 已经做好跨设备同步的部分（剧情检查点 / 用户身份）能从后端恢复
- 切换前可以先发一个版本提醒"即将切签名，请保持联网让进度上传"，让用户的 outbox 都 flush 到服务端

## 6. 验证生成的 keystore 信息

```bash
keytool -list -v \
  -keystore android/app/omao-release.jks \
  -alias omao
```

需要确认：
- `Owner`：跟 -dname 一致
- `Valid from ... until ...`：100 年
- `Signature algorithm name: SHA256withRSA`
- `Subject Public Key Algorithm: 2048-bit RSA key`

## 7. CI 上怎么处理

未来上 CI 时不要把 jks 提交进 git：
- jks 文件作为 secret 上传到 CI（base64 编码后存到 secrets）
- `key.properties` 由 CI 在 build 前生成，从 secret 注入密码

具体方案等真要上 CI 时再说。
