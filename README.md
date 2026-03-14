# Pure Assembly Discord Network Node

Windows向けに**すべてx64アセンブリ (NASM)** で書かれた、依存ライブラリゼロのベアメタルなDiscord Botです。

このプロジェクトでは、C++やPython、Node.jsなどの高水準言語やランタイムを完全に排除しています。コンソールからのキーボード入出力、文字列の解析、そしてDiscord REST APIへのセキュアなHTTPS接続に至るまで、すべてアセンブリ言語から直接Windows API (`WinHTTP`, `kernel32`) を呼び出して処理します。

---

## 🚀 特徴

- **高水準言語の使用率 0%**: ネットワーク層からCLIインターフェースまで、アプリケーション全体が純粋なアセンブリで書かれています。
- **極小のフットプリント**: メモリオーバーヘッドがほぼゼロの、信じられないほど小さい実行ファイルにコンパイルされます。
- **ネイティブな Windows API 統合**: 外部ライブラリ（`libcurl`やOpenSSLなど）を一切使用せず、`WinHttpConnect` と `WinHttpSendRequest` を直接叩いてSSL/TLS暗号化されたJSON通信を行います。
- **カスタム NASM マクロ**: 独自の便利なマクロ（`declare_utf16`, `declare_header`）を実装することで、Windows APIが要求するワイド文字（UTF-16）の問題をアセンブリ上で美しく解決しています。

## 💻 動作要件

- **OS**: Windows 8 / 10 / 11 (64-bit)
- **アーキテクチャ**: x86_64 / AMD64
- **依存関係**: なし。WindowsのネイティブDLL (`kernel32.dll`, `winhttp.dll`) のみを使用・リンクします。

### ビルドに必要なもの
ソースコードからBotをコンパイルする場合、以下のツールが必要です：
1. **[NASM (Netwide Assembler)](https://www.nasm.us/)**: v2.x 以降
2. **GCC (MinGW-w64 など)**: コンパイルされた `.obj` ファイルを Windows API ライブラリ (`-lwinhttp`, `-lkernel32`) と合体（リンク）させるためのリンカーとしてのみ使用します。

## ⚙️ セットアップと設定

ビルドする前に、`.env.inc` ファイルを作成し、ご自身のDiscord Botトークンと、送信先のチャンネルIDを設定する必要があります。

1. `.env.inc` ファイルを作成します

2. `.env.inc` を開き、以下のマクロ定義を編集します：
   ```; .env.inc - Discord Configuration
      ; このファイルは絶対にGitHubなどの公開リポジトリにはコミットしないでください (Add to .gitignore)
      ; --- Discord API Endpoint (UTF-16) ---
      %define CONFIG_CHANNEL_ID "/api/v10/channels/YOUR_CHANNEL_ID/messages"
      ; --- HTTP Headers (UTF-16) ---
      ; "Authorization: Bot YOUR_TOKEN_HERE" の形式で指定します
      %define CONFIG_BOT_TOKEN "Authorization: Bot YOUR_TOKEN"
   ```

   - `YOUR_CHANNEL_ID` を送信先のDiscordチャンネルIDに書き換えます。
   - `YOUR_TOKEN` をご自身のDiscord Botトークンに書き換えます。

3. `.gitignore` ファイルに `.env.inc` を追加して、GitHubなどの公開リポジトリにコミットしないようにしてください。

   ```gitignore
   .env.inc
   ```

## 🔨 ビルド方法

コンパイルからリンクまでを全自動で行うバッチスクリプト (`build.bat`) が用意されています。`nasm` と `gcc` にパス（PATH）が通っているターミナルで実行してください：

```cmd
> build.bat
```

内部では以下の2つのコマンドが実行されます：
1. `nasm -f win64 main.asm -o main.obj`
2. `gcc main.obj -o main.exe -lwinhttp -lkernel32`

## 遊び方 / 使い方

コンパイルされた実行ファイルを起動します：
```cmd
> main.exe
```

CUIベースの対話型プロンプトが立ち上がります。ここにコマンドを打ち込むことで、アセンブリロジックを通過してDiscordへメッセージが送信されます。

- `!ping` と入力してEnter:  WinHTTP APIを経由して、Discordサーバーへ「Pong!」というペイロードを送信します。
- `!hello` と入力してEnter: 挨拶用のペイロードを送信します。
- `exit` と入力してEnter:  すべてのAPIハンドルを安全に解放し、プログラムを終了します。

## 🧠 アーキテクチャとコードマップ

- **`.bss`**: `ReadFile` 用のバッファや入出力ハンドル、バイトカウンターなど、初期化されていないメモリ空間（変数）を定義しています。
- **`.data`**: Windows APIと互換性を持たせるための静的なUTF-16文字列、HTTPヘッダー、JSONペイロード、UIのプロンプトテキストなどを定義しています。
- **`.text (main)`**: プログラムのエントリポイントです。`STD_INPUT_HANDLE` と `STD_OUTPUT_HANDLE` を取得し、画面にUIプロンプトを描画しながら、Win32 `ReadFile` を使って入力待機の無限ループに入ります。
- **`.text (ProcessMessage)`**: 入力された文字列を、1バイトずつ高速に直接メモリ比較してコマンドを解析します（例：1バイト目が `!` で、2バイト目が `p` かどうか）。
- **`.text (SendDiscordMessageASM)`**: コアとなるネットワークスタックです。x64のシャドウスペースとスタックアライメントを準備し、5つのWinHTTP APIを順番に呼び出します。JSONペイロードのポインタを動的にリクエストに乗せ、通信後はすべてのハンドルを安全に解放します。標準的なHTTPエラーは `GetLastError` で捕捉してコンソールにプリントします。
