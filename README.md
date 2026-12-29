# GSApp

iPhoneだけで、撮影からGaussian Splattingの学習、表示までを行うiOSアプリ。

- 対象: iPhone 15 Pro〜17 Pro（Pro Maxを含む）、iOS 26以上
- 学習: [msplat](https://github.com/rayanht/msplat)（Apache 2.0）をiPhone向けにビルドして使う
- 表示: [MetalSplatter](https://github.com/scier/MetalSplatter)（MIT）

## ビルド

必要なもの: Apple SiliconのMac、Xcode 27.3、Metal Toolchain、CMake、XcodeGen

```sh
brew install cmake xcodegen
xcodebuild -downloadComponent MetalToolchain   # 未導入のとき

GIT_LFS_SKIP_SMUDGE=1 git submodule update --init   # msplat のサンプルデータは取らない
scripts/build-msplat.sh                              # MsplatCore.xcframework と metallib を作る
xcodegen generate                                    # GSApp.xcodeproj を作り直すとき
open GSApp.xcodeproj
```

Xcodeで GSApp ターゲットの Signing & Capabilities から署名のチームを選び、iPhoneを選んで実行する。
コマンドラインからは次のとおり。

```sh
xcodebuild -project GSApp.xcodeproj -scheme GSApp \
  -destination 'id=<iPhoneのUDID>' -allowProvisioningUpdates DEVELOPMENT_TEAM=<チームID> build
```

無料のPersonal Teamで初めて入れたときは、iPhoneの 設定 → 一般 → VPNとデバイス管理 で開発元を信頼する。

## テスト

```sh
cd Packages/GSKit
swift test
```

学習の結合テストは、アプリの撮影データと同じ形のフォルダ（`transforms.json`、`points3D.ply`、`images/`）を
`GS_TEST_CAPTURE` に指定したときだけ走る。

```sh
GS_TEST_CAPTURE=/path/to/capture swift test
```

## 構成

| 場所 | 役割 |
| --- | --- |
| `GSApp/` | SwiftUIの画面 |
| `Packages/GSKit/Sources/GSModel` | SwiftDataのモデル、シーンのフォルダ配置 |
| `Packages/GSKit/Sources/GSCapture` | ARKitの撮影、`transforms.json` と `points3D.ply` の書き出し |
| `Packages/GSKit/Sources/GSTraining` | 学習の進行、中断と再開、プリセット |
| `Packages/GSKit/Sources/MsplatBridge` | msplatのC APIを呼び、例外とGPUのエラーをNSErrorにする |
| `Packages/GSKit/Sources/GSViewer` | MetalSplatterでの表示とカメラ操作 |
| `Vendor/msplat` | msplat（submodule） |
| `patches/msplat-gpu-error.patch` | コマンドバッファの失敗を記録し、`msplat_take_gpu_error` で取り出せるようにするパッチ |

設計は「GSアプリ 設計書」にある。

## ライセンス

msplat は Apache License 2.0、MetalSplatter は MIT License。
