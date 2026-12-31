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
| `patches/msplat-camera-depth.patch` | カメラ位置と明るさの補正、LiDARの深度を使った学習を足すパッチ |
| `scripts/bench-msplat.sh` | 学習の時間、粒の数、画質をMacで測る |

設計は「GSアプリ 設計書」にある。

## 撮影する写真の選び方

- 露出とホワイトバランスは、撮影の始めに合わせて固定する。写真ごとに明るさが変わると、学習で同じ場所の色が合わなくなるため。最初は撮りたい物に向けておく
- ARKitの位置と露出が1秒落ち着いてから撮り始める。始めた直後は位置がずれやすいため
- 秒速0.8mより速く動くと写真を残さない。その間は「ゆっくり動いてください」と出す
- 撮影ボタンのまわりの輪は50枚でいっぱいになり、右上のチェックが青くなる。20枚から終えられる
- 終えるボタンを押す直前の1秒に撮った写真は捨てる（20枚は残す）。スマホを下ろす途中の床や指が写るため
- 10cmか10度動くごとに、0.2秒の間で一番くっきりしたフレームを残す。無地の壁、真っ暗、ひどいブレしかなければ残さず、「はっきり写っていません」と出す

## 範囲

編集の「範囲」で、撮った物のまわりだけを残し、天井や背景を隠せる。スライダーの右端がすべて表示で、左へ動かすほど狭くなる。

- 中心は、写真の真ん中に写っている物の位置。写真ごとに中央のLiDARの深度から求め、その中央値を使う。深度のある写真が4枚に満たない遠景では、最初の視点の回転の中心を使う
- 中心から半径の外にある粒を隠す。物に触れている床や台は、半径の中なら残る
- `scene.ply` は変えず、中心と半径だけをSwiftDataに保存する。いつでも戻せて、再学習もいらない
- 表示、サムネイル、共有するファイルが同じ範囲になる。共有用には、範囲の中の粒だけを `shared/scene.ply` に書く。再学習が終わったときも同じ範囲で作り直す
- 点群の表示には効かない

`GS_TEST_SCENES` にシーンのフォルダが並ぶ場所を指定してテストを走らせると、範囲を4段階に変えた結果を確かめられる。
`GS_TEST_OUTPUT` も指定すると、その画像を書き出す。

## 遠景の初期点

LiDARの点は4mまでしか使わないので、そのままだと遠くの建物や空に初期点がなく、手前の粒が引き伸ばされて背景が前に出てくる。
学習を始めるとき、4mより遠い画素の方向に4〜40mの点を足したデータセットを `training/dataset/` に作り、msplatに渡す。
`capture/` の `points3D.ply` は変えないので、点群表示に出るのはLiDARで測った点だけになる。

## 学習中の補正

どの設定でも、学習しながら次の3つを合わせる。値は `TrainingPreset+Parameters.swift` にある。

- カメラの位置と向き: ARKitの位置には数cmのずれが残り、そのままだと文字や細い物がぼける。写真ごとに学習で直す
- 明るさ: 写真ごと、色ごとの明るさの差を学習で合わせる。露出を固定する前に撮ったシーンにも効く
- 深度: 写真と一緒に撮ったLiDARの深度（信頼度が高い、4mまでの画素）に、粒の奥行きを合わせる

補正したカメラは `training/checkpoint.msplat` に入り、中断しても続きから再開する。`capture/` は変えない。

iPhone 17 Proで撮った7シーンを標準で学習した結果（補正なし → あり、各1回）。8枚に1枚を学習から外して測る。
外した写真の位置と明るさにもずれがあるので、できたシーンに合わせてから比べている。
深度のずれは、外した写真でのLiDARとの差の割合。同じ設定でも、PSNRは学習のたびに0.5dBほど、まれに1dB以上変わる。

| シーン | PSNR | SSIM | 深度のずれ（深度なし → あり） |
| --- | --- | --- | --- |
| C71B6C17 | 25.71 → 26.00 | 0.734 → 0.755 | 31% → 3% |
| E553B453 | 24.93 → 25.42 | 0.729 → 0.750 | 6% → 4% |
| 4A33C511 | 19.89 → 20.66 | 0.732 → 0.739 | 29% → 7% |
| 24781048 | 19.32 → 21.13 | 0.577 → 0.638 | 16% → 4% |
| 0D2AB535 | 19.13 → 19.52 | 0.655 → 0.673 | 4m以内の深度なし |
| F78AA4ED | 18.32 → 18.73 | 0.505 → 0.546 | 7% → 7% |
| 1662F6BF | 17.30 → 17.62 | 0.671 → 0.678 | 12% → 10% |

「きれい」は3000回学習する。4シーンを960×720で比べた平均は、標準が21.49dB、きれいの2000回が21.46dB、3000回が21.81dB、4000回が22.06dB。
4000回は粒が増えてメモリを約0.8GB多く使うので、約0.3GBで済む3000回にしている。

`scripts/bench-msplat.sh` に学習用のデータセット（`training/dataset/`）を渡すと、補正なし、補正あり、枝刈りありを比べられる。
`capture/` を渡したときは深度を使わない。

## InstantGSの枝刈り

[InstantGS](https://github.com/jonggul2/InstantGS)（[論文](https://arxiv.org/abs/2612.29510)）の手法のうち、
消しても画質が落ちにくい粒を選んで消す部分をmsplatに実装している。初期状態はオフで、
Xcodeのスキームの Arguments Passed On Launch に `-evidencePruning YES` を足すとオンになる。

粒の分割が終わったあとに25%ずつ消す（速さ優先は500回目、標準は1000回目と1200回目、きれいは1500回目と1800回目）。
Macでの比較は次のとおり。8枚に1枚を学習から外し、その写真で画質を測る。

```sh
scripts/bench-msplat.sh /path/to/capture standard
```

gardenの写真40枚、Apple M5での結果（オフ → オン。速さ優先と標準は3回の平均、きれいは1回）。
「学習中の補正」を入れる前の測定で、きれいは2000回のときの値。

| 設定 | 学習時間 | 粒の数 | PSNR | SSIM |
| --- | --- | --- | --- | --- |
| 速さ優先 | 3.67秒 → 3.47秒 | 14.3万 → 10.7万 | 23.04 → 22.84 | 0.759 → 0.753 |
| 標準 | 9.00秒 → 7.67秒 | 23.3万 → 13.1万 | 24.00 → 23.89 | 0.790 → 0.789 |
| きれい | 14.67秒 → 13.01秒 | 26.6万 → 15.0万 | 22.66 → 22.51 | 0.696 → 0.687 |

## ライセンス

msplat は Apache License 2.0、MetalSplatter は MIT License。
