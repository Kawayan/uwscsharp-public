# リファクタリング計画

2026-11-26 にコードベース全体（src 約9.7万行、tests 約16万行）を調べた結果をもとに、リファクタリングの対象と進め方をまとめます。

## 基本方針

- 動作を変えない変更だけを行います。例外として、安全性を高めるガードの追加（フェーズ1）は、明記したうえで含めます。
- フェーズごとに、ビルドと関連テストが通ることを確かめてからコミットします。
- 影響が大きい項目は当初の作業範囲から外し、方針を決めてから進めます。

## 調査で見つかった課題

| # | 課題 | 優先度 | 今回の扱い |
|---|---|---|---|
| 1 | Sandbox で実行しているかの判定が25か所にばらばらに書かれ、判定のない検証がある | 高 | フェーズ1で実施 |
| 2 | 記録処理でウィンドウメッセージやイベント種別が数値のまま使われている | 中 | フェーズ2で実施 |
| 3 | 同じ Win32 API の宣言が複数のファイルで重複している | 中 | フェーズ3で実施 |
| 4 | WPF プロジェクトのソースの約6割を占めた検証コードが製品 EXE に含まれていた | 中 | 検証用ビルドに分離（実施記録参照） |
| 5 | 180行を超える長いメソッドがある | 低 | 計画に挙げた5件を分割（実施記録参照） |

## フェーズ1: Sandbox 判定の統一

### 現状
- `src/UWSCSharp.Wpf` の25か所で、`Environment.UserName` を `"WDAGUtilityAccount"` と比べています。
- 書き方は少なくとも5通りあり、大文字・小文字を区別するもの（`==` / `!=`）としないもの（`StringComparison.OrdinalIgnoreCase`）が混ざっています。
- `AssociationRegistrationVerification` は、コメントでは「使い捨てSandbox内だけで実行」としているのに判定がありません。通常の PC で `--verify-association-registration` を実行すると、HKCU の `.uws` の関連付けを書き換えます。

### 変更内容
- `SandboxEnvironment.IsCurrent`（大文字・小文字を区別しない比較）を追加し、src の判定をすべてこれに置き換えます。
- 判定に失敗したときのメッセージや例外の種類は、各か所の現状のまま変えません。
- `AssociationRegistrationVerification.Run` に Sandbox の判定を追加します。**これは動作の変更です**（Sandbox の外では実行しないようになります）。

### 範囲外
- tests の判定（約200か所）は、ほぼすべてが `Assert.Equal("WDAGUtilityAccount", Environment.UserName)` という同じ書き方に揃っているので、今回は変えません。

### 確認方法
- WPF プロジェクトのビルド
- `RecordingUiRuntimeTests` のうち、Sandbox 専用を除くもの

## フェーズ2: 記録処理の定数化

### 現状
- `BasicRecorder` には、ウィンドウメッセージの16進数（`0x201`、`0x20c` など）、フックの種類（`13`、`14`）、注入フラグ（`0x10`、`1`）がそのまま書かれています。
- 記録イベントの種類（`InputEvent.Kind` の 0〜5）が数値のままで、`Kind is 1 or 2` のような条件の意味を、コードから読み取れません。

### 変更内容
- 低レベル入力のメッセージ・フック種類・フラグを、名前付き定数として `Native` に追加します。`Native` の既存の命名規則（`WmGetText` など）に合わせます。
- `InputEvent.Kind` を `RecordedInputKind` enum に変更します。値は次のとおりです。

| 値 | 名前 | 意味 |
|---|---|---|
| 0 | `Key` | キーの押下・解放 |
| 1 | `MouseMove` | マウス移動 |
| 2 | `MouseButton` | 座標付きのマウスボタン |
| 3 | `ButtonRelease` | 座標なしのボタン解放（フック復旧時の補完） |
| 4 | `Wheel` | ホイール |
| 5 | `WindowMovement` | ウィンドウの移動・サイズ変更 |

- 押下・解放の状態（1 / 2）は、生成するスクリプトの `KBD(…,1)` / `BTN(…,2)` の引数とそのまま対応しています。ホイールでは回転量、ウインドウ移動では段階と、種類ごとに意味も違うため、数値のまま残し、`InputEvent` のコメントで意味を説明します。

### 確認方法
- Windows プロジェクトのビルド
- 記録関連のテスト（`FullyQualifiedName~Recording`、Sandbox 専用を除く）。生成されるスクリプトが変わらないことを、既存のテストで確認します。

## フェーズ3: Win32 API 宣言の集約

### 現状
- `UWSCSharp.Wpf` は `InternalsVisibleTo` で `UWSCSharp.Windows` の `Native` を使えるのに、`GetForegroundWindow`、`GetWindowThreadProcessId`、`PostMessageW` などを独自に宣言しているファイルがあります。

### 変更内容
- `Native` に同じシグネチャの宣言が既にある API は、WPF 側の独自宣言を削除して `Native` を使うようにします。
- シグネチャが違うもの（引数の型や構造体が違うもの）は、無理にまとめません。対象外とした理由を、このドキュメントの実施記録に残します。

### 確認方法
- WPF プロジェクトのビルド
- 関係する検証を実行するテストのうち、Sandbox 専用を除くもの

## 当初の作業範囲から外した項目

### 検証用コードの製品 EXE からの分離（課題4）
当初の調査では、`src/UWSCSharp.Wpf/Diagnostics` は69ファイル・約1.35万行で、WPF プロジェクトのソース全体の約62%を占めていました。その後、同じプロジェクトに検証用ビルドを追加し、診断コマンドを使うテストと README 撮影を切り替えたうえで、製品 EXE のコンパイル対象から検証コードを外しました。

### 長いメソッドの分割（課題5）
`NativeDllArgumentPlan.Create`（約276行）、`Interpreter.StartThreadAsync`（約243行）、`App.OnStartup`（約242行）、`NativeSelectionDialog.Create`（約237行）、`SchedulerWorkerClient.RunCoreAsync`（約202行）などがあります。

当初は対象外としていました。その後、計画に挙げた5件を処理のまとまりごとに分割しました。結果は実施記録に記載します。

## 実施記録

各フェーズを終えたら、ここに結果を追記します。

### フェーズ1（完了）
- `src/UWSCSharp.Wpf/Diagnostics/SandboxEnvironment.cs` を追加し、src の判定25か所（24ファイル）をすべて `SandboxEnvironment.IsCurrent` に置き換えました。src から `"WDAGUtilityAccount"` の直接比較はなくなりました。
- `AssociationRegistrationVerification.Run` に判定を追加しました。通常の PC で `--verify-association-registration` を実行すると、レジストリを変更せずに終了コード1で終わることを確認しました。
- 確認: WPF プロジェクトのビルド（エラー・警告なし）、`RecordingUiRuntimeTests`（Sandbox 専用を除く3件）すべて成功。

### フェーズ2（完了）
- `Native.LowLevelInput.cs` を追加し、低レベル入力のメッセージ、フックの種類、注入フラグ、右 Shift のスキャンコード、WinEvent の ID を名前付き定数にしました。`BasicRecorder` と `WindowMovementMonitor` の数値リテラルを置き換えています。フックの `wParam` は `nint` で届き、`uint` の定数ではパターン照合できないため、メッセージの定数は `int` にしました。
- `InputEvent.Kind` を `RecordedInputKind` enum に変更しました。テストの中で `InputEvent` を作っている17か所も、enum の名前に置き換えています。リテラルの `0` は enum に暗黙変換されてエラーにならないため、残っていた3か所も確認して揃えました。
- キー状態の判定に使う `0x8000`（`GetAsyncKeyState` の押下ビット）は、よく知られた慣用表現なので残しました。
- 確認: ソリューション全体のビルド（エラー・警告なし）、記録関連のテスト（Sandbox 専用を除く96件）すべて成功。

### フェーズ3（完了）
- `Native` と戻り値・引数の型が完全に一致する WPF 側の宣言33か所（13ファイル）を削除し、呼び出し側を `Native.…` に置き換えました。別名で宣言していたもの（`StopOptionsPostMessage`、`PauseProbeForeground`、`PositionIsIconic` など）も、元の API 名で呼ぶようにしています。
- 対象: `GetForegroundWindow`、`GetWindowThreadProcessId`、`IsWindow`、`IsWindowVisible`、`IsIconic`、`IsZoomed`、`ShowWindow`、`SetWindowPos`、`SetForegroundWindow`、`PostMessageW`、`GetAncestor`、`MonitorFromWindow`、`GetWindowLongW`、`IsWindowEnabled`、`SetPhysicalCursorPos`、`GetAsyncKeyState`
- 製品コードでは `LogWindow`（`LogWindow.Placement.cs`、`LogWindow.xaml.cs`）と `MainWindow`（`MainWindow.Hotkeys.cs`）が対象です。partial クラスの別ファイル（`MainWindow.xaml.cs`、`MainWindow.Launcher.cs`）からの呼び出しも置き換えました。
- 対象外としたもの:
  - 引数の構造体が違うもの: `SendInput`（3か所）、`GetWindowRect`（3か所）、`GetPhysicalCursorPos` と `WindowFromPoint`（`TrayShellInteractionVerification`）。それぞれ独自の構造体で定義しており、`Native` の構造体へ移すと構造体のレイアウトを照合し直す必要があるため、今回は残しました。
  - `Native` クラスにまだ宣言がないもの: `RegisterHotKey` / `UnregisterHotKey`（`MainWindow.Hotkeys.cs`、`SchedulerWorkerPlaybackHost.cs`、`ScriptHotkeyVerification.cs`、`StopOptionsVerification.cs`）、`GetDpiForWindow` など。`Native` への追加は、引数の型（`key` が `int` か `uint` か）を揃える判断が必要なため、別の作業にします。
- 実装時の確認: ソリューション全体のビルド（エラー・警告なし）、ヘッドレステスト（`scripts/test-headless.ps1`: Core 2385件、IO 290件、Windows 2698件）と `RecordingUiRuntimeTests`（Sandbox 専用を除く3件）すべて成功。

#### Windows Sandbox での追加検証（2026-12-09）

- `main` の `643a725` を .NET SDK 11.0.100 で Release ビルドし、Windows Sandbox（Windows 11 ビルド 26100）の対話セッションでフェーズ3に関連する受け入れテストを実行しました。再実行を含め、対象18件すべての成功を確認しました。
- 対象は記録のクリップボードとコールバックのタイムアウト、停止設定、ウィンドウ位置と設定、ログ設定、Explorer と OLE のドラッグ＆ドロップ、通知領域、ランチとスクリプトのホットキー、スケジューラワーカーとホットキー復元です。通常ファイルの Explorer ドロップは2回とも成功しました。
- 一括実行は15件成功、3件失敗でした。ログ設定はゲストに CLI を配置し、再実行で成功しました。通知領域は非表示アイコン表示ボタンの識別で止まり、別のゲストでの再実行では成功しました。フェーズ3の差分だけを戻した比較ビルドでも通知領域テストは成功しました。
- 記録コールバックは最初に GUI 検証用の初期化ファイルが不足し、配備後の再実行では入力先が前面にあることを確認できずに止まりました。初期化済みの新しいゲストで単独実行し、タイムアウト後の再開と停止の再試行の両方が成功しました。

#### CLI と GUI 初期化を済ませた Windows Sandbox での一括検証（2026-12-09）

- `main` の `3a79568` を Release ビルドし、新しい Windows Sandbox（Windows 11 ビルド 26100）に CLI を配置しました。対話セッションで GUI 検証用の初期化が成功したことを確認し、前回と同じ18件を1回のテスト実行にまとめました。**16件成功、2件失敗、未実行0件**でした。通知領域とログ設定はこの一括実行で成功しました。
- `RecordingCallbackTimeout` は、警告後の再開と停止の再試行の両ケースで、検証用ウィンドウが前面にあることを確認できず、キー入力前に失敗しました。
- `SchedulerHotkeyRestoreTests.ActualParentHotkeyConflictPreservesFailureAndUnrecoveredSlot` は、親プロセスのホットキー登録後に、キー入力先として所有するウィンドウが前面にあることを確認できず、`guest-owned-focus-established-before-key-input` で失敗しました。

#### Windows Sandbox のバックグラウンドモードでの一括検証（2026-12-09）

- `main` の `3a79568` の Release 成果物を、新しいゲストに CLI とともに配備しました。調査用リポジトリの既存ランナーを `--phases background` で実行し、GUI 初期化の成功後に、前回と同じ18件を VSTest で一括実行しました。**15件成功、3件失敗、未実行0件**でした。ログ設定は成功しました。
- ホスト側の Sandbox ウィンドウは、実行中の全503サンプルで背面かつ非最小化でした。ホストの最終入力時刻はサンプル間で44回変化しました。
- `RecordingCallbackTimeout` と `SchedulerHotkeyRestoreTests.ActualParentHotkeyConflictPreservesFailureAndUnrecoveredSlot` は今回も、ゲスト内の検証用ウィンドウが前面にあることを確認できず、キー入力前に失敗しました。`TrayShellInteractionTests.GuestMouseUsesExplorerIconAndDismissesOutsideTheMenu` は、Explorer の非表示アイコン表示ボタンの識別で失敗しました。

#### GUI 検証の修正と再実行（2026-12-09）

- 記録コールバックとスケジューラのホットキー復元では、既存の Sandbox 入力先準備を使い、所有ウィンドウの前面化と編集欄のキーボードフォーカスを確認してからキーを送るようにしました。期限内に確保できなければ、対象と実際の前面ウィンドウのハンドル、プロセス ID、編集欄の状態を記録します。
- 通知領域の検証は、Explorer が座標直下の画像要素を返したときも親要素をたどり、同じ座標を含む対象アイコンまたは非表示アイコン表示ボタンを確認してからクリックするようにしました。
- 修正後の最初のバックグラウンド一括実行は17件成功、1件失敗でした。通知領域とホットキー復元は成功しました。記録コールバックは検証ウィンドウが前面にあっても編集欄が折りたたまれており、フォーカスを取得できなかったため、入力先の準備前に編集欄を開くようにしました。
- 再ビルドは警告・エラーなしでした。CLI の配置と GUI 初期化を済ませた新しいゲストで、同じ18件を一括再実行し、**18件成功、失敗・未実行0件**を確認しました。ホスト側の Sandbox ウィンドウは全598サンプルで背面かつ非最小化でした。この実行では、ホストの最終入力時刻に変化はありませんでした。

#### ホットキーと DPI の Win32 API 宣言の集約（2026-12-09）

- フェーズ3で別作業にした `RegisterHotKey`、`UnregisterHotKey`、`GetDpiForWindow` を `Native` に追加し、製品と診断コードの呼び出しを集約しました。仮想キーの型は Win32 の `UINT` に合わせて `uint` に統一しました。登録・解除では Win32 のエラーを取得できるようにし、解除時に未登録を許容する既存の判定を維持しました。
- Release のソリューションビルドは警告・エラーなしでした。ヘッドレステストは Core 2385件、IO 290件、Windows 2699件がすべて成功しました。
- フェーズ3の18件にホットキー、バルーン、停止フォームのテストを加え、バックグラウンドモードで47件を実行しました。最初の実行は45件成功、2件失敗でした。集約前の `75581ef` でも、ホットキーのフロントエンドテスト6件のうち同じ2件が WPF の終了待ちでタイムアウトしました。該当テストは F10 単独を送っていたため、既定の停止操作である Alt+F10 を送るように直しました。
- 修正後に同じ47件を新しい Sandbox で一括再実行し、**47件成功、失敗・未実行0件**を確認しました。ホスト側の Sandbox ウィンドウは全870サンプルで背面かつ非最小化でした。この実行ではホストの最終入力時刻に変化はありませんでした。

#### 入力と座標の Win32 API 宣言の集約（2026-12-10）

- `GetWindowRect` の WPF 側3か所、通知領域の `GetPhysicalCursorPos` と `WindowFromPoint` を、`Native.Rect`・`Native.Point` を使う共通宣言に置き換えました。座標の種類と DPI スコープは従来どおりです。
- 記録のタイムアウト、一時停止中のホットキー、OLE ドロップの `SendInput` を共通宣言に置き換えました。既存のイベント順序と成否判定を保ち、入力構造体のサイズは `Marshal.SizeOf<Native.Input>()` で取得します。記録のタイムアウト検証は、意図的に使っている `keybd_event` の経路も引き続き通ります。
- x64 のビルド済みアセンブリから `POINT`、`RECT`、`INPUT` のサイズとフィールド位置を照合し、ログウィンドウの配置・モニター情報に埋め込んだ `RECT` の位置も確認しました。Release のソリューションビルドは警告・エラーなし、ヘッドレスは5,374件すべて成功しました。
- CLI の配置と GUI 初期化を済ませた新しい Windows Sandbox で、フェーズ3の18件に入力と単一ファイルのドロップのテストを加えて一括実行しました。**33件成功、失敗・未実行0件**でした。ホスト側の Sandbox ウィンドウは全625サンプルで背面かつ非最小化で、ホストの最終入力時刻はサンプル間で7回変化しました。

#### WPF の検証用ビルドの追加（2026-12-10）

- 同じ WPF プロジェクトを `-p:UwscWpfVerificationBuild=true` でビルドできるようにし、通常ビルドと検証用ビルドの出力・中間ファイルを分けました。Windows テストのビルドは両方を用意します。Release の検証用 EXE は `artifacts/bin/UWSCSharp.Wpf/release/verification/UWSCSharp.Wpf.exe` に出力します。
- 検証コマンドを使うテストと README 撮影を検証用 EXE に切り替えました。通常の WPF 起動や関連付けを直接確認するテストは従来の EXE を使い、ログ設定の検証が起動する CLI と通常の WPF も従来の出力を使います。
- Release のソリューションビルドは警告・エラーなしで、ヘッドレステスト5,374件がすべて成功しました。既存の README 撮影スクリプトでも、Windows Sandbox 内で記録・再生し、撮影用の GIF を別ファイルに生成できました。
- Sandbox の初回実行では、検証用の一時配置に関連付け EXE がなくランチャーの2件が失敗し、トレイ復帰の1件は旧タイトルを検索してタイムアウトしました。検証用の一時配置に関連付け EXE を追加し、トレイ復帰の検索は製品と同じタイトル定数を使うようにしました。新しいゲストのバックグラウンド一括実行では **41件成功、失敗・未実行0件**でした。

#### 製品 EXE からの検証コードの除外（2026-12-10）

- 通常の WPF ビルドは `Diagnostics` 配下と検証専用の画面アクセスクラスをコンパイル対象から外し、診断引数のディスパッチも検証用ビルドだけで有効にしました。配布スクリプトは製品用ビルドを明示します。
- Release のソリューションビルドは警告・エラーなしでした。ヘッドレス5,374件と、背景モードの Windows Sandbox で実行した関連付け・ランチャー・予約ワーカーの既存テスト18件がすべて成功しました。発行時の WPF アセンブリのメタデータも調べ、製品用では診断ディスパッチと検証型がなく、検証用では残っていることを確認しました。
- 最初の配布受け入れでは、.NET 11 WPF の単一ファイル発行で `DirectWriteForwarder.dll` が起動時に `BadImageFormatException` を起こしました。混合モード DLL をバンドルの外に出した後も、依存する `vcruntime140_cor3.dll` がバンドル内にあったため起動できませんでした。ZIP と MSI の両方で、混合モード DLL 2点と `ijwhost.dll`、`vcruntime140_cor3.dll` を EXE と同じフォルダーに配置しました。[dotnet/wpf #11842](https://github.com/dotnet/wpf/issues/11842)
- `da50b9a` から作成した ZIP とセットアップ EXE を、Windows Desktop Runtime 未導入の Windows Sandbox（ビルド26100）で検証し、**合格**しました（実行 ID `08846146-6f60-4410-8e77-47f1e70c90f0`）。通常起動でメインウィンドウの応答と正常終了を確認し、製品 EXE と関連付けランチャーで `.uws` の終了コードと出力を確認しました。ZIP の製品 EXE は旧 `--verify-runtime` で終了コード1を返し、検証結果ファイルを生成しませんでした。
- セットアップ EXE の初回検証は Windows Installer のソフトウェア制限ポリシー確認中に120秒の待機上限に達しました。待機上限を5分に延ばした再検証では、この確認を約121秒で通過しました。インストール後の全20ファイルは ZIP とハッシュが一致し、スタートメニューのショートカットの起動先からの通常起動と、セットアップ EXE によるアンインストールが成功しました。[配布受け入れの実行手順](build-wpf-bundle.md#zip-とセットアップ-exe-の受け入れテスト)

### 長いメソッドの分割（2026-12-10）

| メソッド | 変更前 → 変更後 | 分けた処理 |
|---|---:|---|
| `NativeDllArgumentPlan.Create` | 276 → 52行 | 引数の分類、バッファと書き戻し先の組み立て、空文字用の読み取りレイアウト |
| `Interpreter.StartThreadAsync` | 243 → 111行 | 関数と引数の準備、ワーカー内での実行と後始末 |
| `App.OnStartup` | 242 → 144行 | 予約ワーカー、関連付け、ログオン起動設定、コマンドライン実行 |
| `SelectionWindow.Create` | 237 → 135行 | 行ボタンとリスト・コンボボックスの作成 |
| `SchedulerWorkerClient.RunCoreAsync` | 202 → 157行 | 強制終了とプロセス回収、通信タスクの終了確認 |

- Release のソリューションビルドは警告・エラーなしでした。既存のヘッドレス5,374件と、THREAD 62件、DLL 引数73件の対象テストが成功しました。
- Windows Sandbox のバックグラウンドモードで、選択画面、通常・関連付け起動、予約ワーカーの正常終了・切断・異常終了などの既存テスト57件を実行し、すべて成功しました。
