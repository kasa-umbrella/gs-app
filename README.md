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
| `Packages/GSKit/Sources/GSViewer` | MetalSplatterでの表示（GSと点群）とカメラ操作 |
| `Vendor/msplat` | msplat（submodule） |
| `patches/msplat-gpu-error.patch` | コマンドバッファの失敗を記録し、`msplat_take_gpu_error` で取り出せるようにするパッチ |
| `patches/msplat-evidence-prune.patch` | InstantGSの「証拠にもとづく枝刈り」を足すパッチ |
| `scripts/bench-msplat.sh` | 学習の時間、粒の数、画質をMacで測る |

設計は「GSアプリ 設計書」にある。

## 撮影する写真の選び方

- 露出とホワイトバランスは、撮影の始めに合わせて固定する。写真ごとに明るさが変わると、学習で同じ場所の色が合わなくなるため。最初は撮りたい物に向けておく
- ARKitの位置と露出が1秒落ち着いてから撮り始める。始めた直後は位置がずれやすいため
- 10cmか10度動くごとに、0.2秒の間で一番くっきりしたフレームを残す。無地の壁、真っ暗、ひどいブレしかなければ残さず、「はっきり写っていません」と出す

## 遠景の初期点

LiDARの点は4mまでしか使わないので、そのままだと遠くの建物や空に初期点がなく、手前の粒が引き伸ばされて背景が前に出てくる。
学習を始めるとき、4mより遠い画素の方向に4〜40mの点を足したデータセットを `training/dataset/` に作り、msplatに渡す。
`capture/` の `points3D.ply` は変えないので、点群表示に出るのはLiDARで測った点だけになる。

## InstantGSの枝刈り

[InstantGS](https://github.com/jonggul2/InstantGS)（[論文](https://arxiv.org/abs/2612.29510)）の手法のうち、
消しても画質が落ちにくい粒を選んで消す部分をmsplatに実装している。初期状態はオフで、
Xcodeのスキームの Arguments Passed On Launch に `-evidencePruning YES` を足すとオンになる。

粒の分割が終わったあとに25%ずつ消す（速さ優先は500回目、標準ときれいは1000回目と1200回目）。
Macでの比較は次のとおり。8枚に1枚を学習から外し、その写真で画質を測る。

```sh
scripts/bench-msplat.sh /path/to/capture standard
```

gardenの写真40枚、Apple M5での結果（オフ → オン。速さ優先と標準は3回の平均、きれいは1回）。

| 設定 | 学習時間 | 粒の数 | PSNR | SSIM |
| --- | --- | --- | --- | --- |
| 速さ優先 | 3.67秒 → 3.47秒 | 14.3万 → 10.7万 | 23.04 → 22.84 | 0.759 → 0.753 |
| 標準 | 9.00秒 → 7.67秒 | 23.3万 → 13.1万 | 24.00 → 23.89 | 0.790 → 0.789 |
| きれい | 14.67秒 → 13.01秒 | 26.6万 → 15.0万 | 22.66 → 22.51 | 0.696 → 0.687 |

## ライセンス

msplat は Apache License 2.0、MetalSplatter は MIT License。
