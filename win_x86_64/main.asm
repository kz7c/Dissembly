extern printf               ; 標準出力用 (Cランタイム)
extern GetStdHandle         ; Win32 API: コンソールハンドル取得用
extern ReadFile             ; Win32 API: コンソールからの文字入力読み取り用
extern WriteConsoleA        ; Win32 API: コンソールへの文字出力用
extern ExitProcess          ; Win32 API: プログラム終了用
extern WinHttpOpen          ; WinHTTP API: 初期化
extern WinHttpConnect       ; WinHTTP API: サーバーへの接続
extern WinHttpOpenRequest   ; WinHTTP API: HTTPリクエストの作成
extern WinHttpSendRequest   ; WinHTTP API: HTTPリクエストとヘッダー/データの送信
extern WinHttpReceiveResponse ; WinHTTP API: レスポンスの待機
extern WinHttpReadData             ; WinHTTP API: レスポンスデータの読み取り
extern WinHttpCloseHandle   ; WinHTTP API: メモリハンドルの解放
extern WinHttpSetOption     ; WinHTTP API: オプション設定
extern WinHttpAddRequestHeaders ; WinHTTP API: リクエストヘッダーの追加
extern WinHttpWebSocketCompleteUpgrade ; WinHTTP WebSocket: アップグレード完了
extern WinHttpWebSocketSend ; WinHTTP WebSocket: データ送信
extern WinHttpWebSocketReceive ; WinHTTP WebSocket: データ受信
extern WinHttpWebSocketClose ; WinHTTP WebSocket: 接続クローズ
extern GetLastError         ; Win32 API: エラーコードの取得
extern Sleep                ; Win32 API: スリープ用

; =================================================================================
; .bss セクション: 未初期化の変数（実行時にメモリが確保される領域）
; =================================================================================
section .bss
    hStdIn       resq 1     ; 標準入力(キーボード)のハンドルを保存 (1 qword = 64bit)
    hStdOut      resq 1     ; 標準出力(画面)のハンドルを保存
    inputBuffer  resb 256   ; ユーザーが入力した文字を保存するためのバッファ(256バイト)
    bytesRead    resd 1     ; ReadFileで何文字読み取れたかを保存する変数(32bit)
    bytesWritten resd 1     ; WriteConsoleで何文字書き込めたかを保存する変数(32bit)
    dyn_payload  resb 512   ; 動的ペイロード用のバッファ
    responseBuffer resb 4096 ; HTTPレスポンス用のバッファ
    prev_response resb 4096  ; 前回のレスポンスを保存
    mode         resd 1     ; モード: 0=manual, 1=auto
    ws_handle    resq 1     ; WebSocketハンドル
    ws_send_buf  resb 4096  ; WebSocket送信バッファ
    ws_recv_buf  resb 8192  ; WebSocket受信バッファ
    sequence_num resq 1     ; メッセージシーケンス番号
    event_type_buf resb 64   ; イベントタイプバッファ
    message_content_buf resb 2048 ; メッセージ内容バッファ
    hinternet    resq 1     ; WinHTTP session
    hconnect     resq 1     ; Connection handle
    wrequest     resq 1     ; Request handle
    received_len resd 1     ; Received length
    ws_buffer_type resd 1   ; WebSocket buffer type (WinHttpWebSocketReceive 5th arg)
    ws_option_val resd 1    ; WinHttpSetOption value buffer

    ; ---------------------------------------------------------------------------------
    ; マクロ定義: UTF-16文字列 (Windows API用) をきれいに宣言するためのマクロ
    ; WinHTTPなどのWindows APIは、通常のUTF-8ではなく「ワイド文字(UTF-16)」を要求します。
    ; このマクロを使うと、「"Hello"」という文字列が自動的に「'H', 'e', 'l', 'l', 'o'」の
    ; 2バイトずつの配列に分解されてメモリに配置されます。
    ; ---------------------------------------------------------------------------------
    %macro declare_utf16 2
        %1:
        %assign i 1
        %strlen len %2
        %rep len
            %substr char %2 i
            dw char         ; dw = Define Word (2バイト) で1文字ずつ定義
            %assign i i+1
        %endrep
        dw 0                ; 文字列の終わりを示すNull文字 (0)
    %endmacro

    ; マクロ定義: HTTPヘッダーなど改行が必要な長いUTF-16文字列用
    %macro declare_header 2
        %1:
        %assign i 1
        %strlen len %2
        %rep len
            %substr char %2 i
            dw char
            %assign i i+1
        %endrep
    %endmacro


; =================================================================================
; .data セクション: 初期化済みのデータ（文字列や定数）
; =================================================================================
section .data
    msg_title     db "=========================================", 10
                  db "         Welcome to Dissembly!!!         ", 10
                  db "=========================================", 10
                  db "WebSocket mode: Auto-receiving Discord messages. Press Ctrl+C to exit.", 10, 0
    prompt        db 10, "> ", 0
    prompt_len    equ $ - prompt - 1
    
    msg_unknown   db "[ASM Module] Unknown command.", 10, 0
    fmt_success   db "[ASM Network] HTTPS Req Sent. Message delivered! (Status OK)", 10, 0
    fmt_error     db "[ASM Error] Failed at %s, Error Code: %d", 10, 0
    msg_auto_mode db "[ASM Mode] Switched to auto mode. Receiving messages automatically.", 10, 0
    msg_manual_mode db "[ASM Mode] Switched to manual mode.", 10, 0
    msg_ws_error db "[Error] WebSocket connection failed", 10, 0
    msg_received_format db "[Discord] %s", 10, 0
    msg_ws_raw db "[WS Recv] %s", 10, 0
    msg_ws_connected db "[WS] Connected! Waiting for Gateway Hello...", 10, 0
    msg_ws_hello db "[WS] Received Hello (op:10). Sending Heartbeat...", 10, 0
    msg_ws_heartbeat_ack db "[WS] Heartbeat ACK received.", 10, 0
    msg_ws_identify_sent db "[WS] IDENTIFY sent. Waiting for READY...", 10, 0
    msg_ws_dispatch db "[WS] Dispatch event received.", 10, 0
    msg_ws_closed db "[WS] Connection closed by server.", 10, 0
    str_message_create db "MESSAGE_CREATE", 0
    heartbeat_json db '{"op":1,"d":null}', 0
    heartbeat_json_len equ $ - heartbeat_json - 1
    identify_json db '{"op":2,"d":{"token":"', 0
    identify_json_len equ 22  ; length of '{"op":2,"d":{"token":"'
    ; intents: GUILDS(1) + GUILD_MESSAGES(512) + MESSAGE_CONTENT(32768) = 33281
    identify_json2 db '","properties":{"os":"windows","browser":"discord.asm","device":"discord.asm"},"compress":false,"large_threshold":250,"intents":33281}}', 0
    identify_json2_len equ $ - identify_json2 - 1
    
    ; JSON field names
    content_str db "content", 0
    
    ; WebSocket connection step messages
    ws_step1_msg db "WinHttpOpen", 0
    ws_step2_msg db "WinHttpConnect", 0
    ws_step3_msg db "WinHttpOpenRequest", 0
    ws_step4_msg db "WinHttpSetOption", 0
    ws_step5_msg db "WinHttpAddRequestHeaders", 0
    ws_step6_msg db "WinHttpSendRequest", 0
    ws_step7_msg db "WinHttpReceiveResponse", 0
    ws_step8_msg db "WinHttpWebSocketCompleteUpgrade", 0
    ws_recv_error_msg db "WinHttpWebSocketReceive", 0

    ; 外部ファイルからの設定情報の読み込み (.env.inc)
    %include ".env.inc"

    ; --- WinHTTP 通信用定数 (UTF-16 ワイド文字) ---
    declare_utf16 user_agent,   "DiscordAsm/1.0"
    declare_utf16 discord_host, "discord.com"
    declare_utf16 gateway_host, "gateway.discord.gg"
    declare_utf16 post_method,  "POST"
    declare_utf16 get_method,   "GET"
    declare_utf16 http_version, "HTTP/1.1"

    ; --- Discord API エンドポイント (UTF-16) ---
    ; .env.inc の CONFIG_CHANNEL_ID マクロを展開します
    declare_utf16 api_path,     CONFIG_CHANNEL_ID

    ; --- HTTP ヘッダー (UTF-16) ---
    ; .env.inc の CONFIG_BOT_TOKEN マクロを展開します
    declare_header http_headers, CONFIG_BOT_TOKEN
    dw 13, 10    ; \r\n (改行)
    declare_header hdr_content,  "Content-Type: application/json"
    dw 13, 10    ; \r\n
    declare_header hdr_agent,    "User-Agent: DiscordBot (Asm)"
    dw 13, 10, 0 ; 最後の改行とNull文字

    ; --- WebSocket用 ---
    declare_utf16 ws_path, "/?v=10&encoding=json"
    declare_header ws_auth_header, CONFIG_BOT_TOKEN
    dw 13, 10, 0

    ; --- 生Botトークン (IDENTIFY JSON用, UTF-8) ---
    bot_token_raw db CONFIG_BOT_TOKEN, 0
    bot_token_raw_end:
    ; "Authorization: Bot " = 20文字。トークン本体はオフセット20から始まる
    bot_token_offset equ 20

    ; --- 送信用ペイロード JSON (こちらは通常のUTF-8でOK) ---
    payload_pong  db '{"content": "Pong! executed entirely by x64 Assembly."}', 0
    payload_pong_len equ $ - payload_pong - 1
    
    payload_hello db '{"content": "Hello! Input loops and Network stack running purely on NASM."}', 0
    payload_hello_len equ $ - payload_hello - 1

    json_prefix  db '{"content": "', 0
    json_prefix_len equ $ - json_prefix - 1
    json_suffix  db '"}', 0
    json_suffix_len equ $ - json_suffix - 1

    ; --- エラーメッセージ名 ---
    msg_open      db "WinHttpOpen", 0
    msg_connect   db "WinHttpConnect", 0
    msg_request   db "WinHttpOpenRequest", 0
    msg_send      db "WinHttpSendRequest", 0
    msg_receive   db "WinHttpReceiveResponse", 0
    msg_read      db "WinHttpReadData", 0


; =================================================================================
; .text セクション: プログラムの実行コード
; =================================================================================
section .text
    global main

; ---------------------------------------------------------------------------------
; main 関数: プログラムのエントリポイント (起動時に呼ばれる)
; ---------------------------------------------------------------------------------
main:
    ; [関数開始の定型文] 古いベースポインタを保存し、新しいスタックフレームを作る
    push rbp
    mov rbp, rsp
    ; Windows x64 APIを呼ぶための「シャドウスペース(32byte)」＋変数のスペースを確保
    sub rsp, 48

    ; --- コンソールの出力ハンドルの取得 ---
    mov ecx, -11                ; -11 = STD_OUTPUT_HANDLE (画面)
    call GetStdHandle
    mov [rel hStdOut], rax      ; 結果(RAX)をhStdOut変数に保存

    ; --- コンソールの入力ハンドルの取得 ---
    mov ecx, -10                ; -10 = STD_INPUT_HANDLE (キーボード)
    call GetStdHandle
    mov [rel hStdIn], rax       ; 結果をhStdInに保存

    ; タイトル文字の表示
    lea rcx, [rel msg_title]    ; 第1引数 (RCX) に文字列のアドレスを入れる
    call printf

    ; 自動モード開始
    jmp .auto_mode

.auto_mode:
    ; WebSocket接続を開始
    call WebSocketConnectFunc
    test rax, rax
    jz .ws_failed
    
    ; 接続成功メッセージ
    lea rcx, [rel msg_ws_connected]
    call printf
    
    ; イベントループ開始（Hello受信 → Heartbeat → IDENTIFY の順で処理される）
    call WebSocketEventLoopFunc
    jmp .auto_mode

.ws_failed:
    lea rcx, [rel msg_ws_error]
    call printf
    add rsp, 8
    ; 5秒待機して再試行
    mov ecx, 5000
    call Sleep
    jmp .auto_mode

.exit_app:
    xor ecx, ecx                ; 終了コード = 0
    call ExitProcess            ; アプリを無事に終了する


; ---------------------------------------------------------------------------------
; SendDiscordMessageASM: HTTP POSTを使ってDiscordへメッセージを送る
; RCX = ペイロード(JSON)のアドレス, RDX = ペイロード(JSON)の文字長
; ---------------------------------------------------------------------------------
SendDiscordMessageASM:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    ; Windows APIを呼ぶためのシャドウスペース(32) + 第5引数以降を乗せるスペースなどを確保
    ; (16の倍数になるように調整 = スタックアライメント)
    sub rsp, 56

    ; 受け取った引数を破壊されないレジスタ(r12, r13)に避難しておく
    mov r12, rcx        
    mov r13d, edx       

    ; --- 1. WinHttpOpen (WinHTTP機能の初期化) ---
    lea rcx, [rel user_agent]   ; 引数1: ユーザーエージェント名
    mov rdx, 0                  ; 引数2: プロキシのタイプ(0=なし)
    xor r8, r8                  ; 引数3: プロキシ名(0)
    xor r9, r9                  ; 引数4: プロキシバイパス(0)
    mov qword [rsp+32], 0       ; 引数5(スタック): フラグ(0)
    call WinHttpOpen
    test rax, rax
    jz .send_err_open
    mov r14, rax                ; hSessionのハンドルをr14に保存

    ; --- 2. WinHttpConnect (Discord.comへHTTPS接続) ---
    mov rcx, r14                ; 引数1: hSession
    lea rdx, [rel discord_host] ; 引数2: 接続先ドメイン名 "discord.com"
    mov r8, 443                 ; 引数3: HTTPSのポート番号
    xor r9, r9                  ; 引数4: 予約領域(0)
    call WinHttpConnect
    test rax, rax
    jz .send_err_connect
    mov r15, rax                ; hConnectハンドルをr15に保存

    ; --- 3. WinHttpOpenRequest (POSTリクエストの設定) ---
    mov rcx, r15                ; 引数1: hConnect
    lea rdx, [rel post_method]  ; 引数2: メソッド "POST"
    lea r8, [rel api_path]      ; 引数3: エンドポイント "/api/.../messages"
    lea r9, [rel http_version]  ; 引数4: バージョン "HTTP/1.1"
    mov qword [rsp+32], 0       ; 引数5: リファラー(0)          
    mov qword [rsp+40], 0       ; 引数6: Accept Type(0)          
    mov qword [rsp+48], 0x00800000 ; 引数7: WINHTTP_FLAG_SECURE (必ずセキュアなSSL通信を行う)
    call WinHttpOpenRequest
    test rax, rax
    jz .send_err_request
    mov rbx, rax                ; hRequestハンドルをrbxに保存

    ; --- 4. WinHttpSendRequest (実際のデータを送信開始) ---
    mov rcx, rbx                ; 引数1: hRequest
    lea rdx, [rel http_headers] ; 引数2: Authorizationなどのヘッダー文字群
    mov r8, -1                  ; 引数3: ヘッダー文字長 (-1にすると自動で数えてくれる)
    mov r9, r12                 ; 引数4: ペイロード(JSONメッセージ)のアドレス
    ; x64では5つ目以降の引数は「スタック」へ順番に置くルール
    mov eax, r13d
    mov qword [rsp+32], rax     ; 引数5: オプションデータの長さ
    mov qword [rsp+40], rax     ; 引数6: トータルのデータ長さ
    mov qword [rsp+48], 0       ; 引数7: コンテキスト値(0)
    call WinHttpSendRequest
    test eax, eax               ; 通信成功したか(0以外が返ってきたか)チェック
    jz .send_err_send

    ; --- 5. WinHttpReceiveResponse (サーバーからの返答を受信) ---
    mov rcx, rbx
    xor rdx, rdx
    call WinHttpReceiveResponse

    ; 成功を画面に出力
    lea rcx, [rel fmt_success]
    call printf

; --- 終了処理 (各種メモリハンドルのお掃除) ---
.send_cleanup:
    test rbx, rbx
    jz .send_clean_connect
    mov rcx, rbx
    call WinHttpCloseHandle
.send_clean_connect:
    test r15, r15
    jz .send_clean_session
    mov rcx, r15
    call WinHttpCloseHandle
.send_clean_session:
    test r14, r14
    jz .send_end
    mov rcx, r14
    call WinHttpCloseHandle
    jmp .send_end

; --- エラーダイアログ出力処理 ---
.send_err_open:
    lea r12, [rel msg_open]
    jmp .send_print_err
.send_err_connect:
    lea r12, [rel msg_connect]
    jmp .send_cleanup
.send_err_request:
    lea r12, [rel msg_request]
    jmp .send_cleanup
.send_err_send:
    lea r12, [rel msg_send]
    jmp .send_cleanup

.send_print_err:
    call GetLastError           ; なぜ失敗したのかのエラーコードを取得(EAXに入る)
    mov r8d, eax                ; 引数3: エラーコード
    mov rdx, r12                ; 引数2: 失敗した関数名
    lea rcx, [rel fmt_error]    ; 引数1: フォーマット文字
    call printf
    jmp .send_cleanup

.send_end:
    ; レジスタをスタックから順番に復元
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    mov rsp, rbp
    pop rbp
    ret


; ---------------------------------------------------------------------------------
; ReceiveDiscordMessageASM: HTTP GETを使ってDiscordからメッセージを受信
; ---------------------------------------------------------------------------------
ReceiveDiscordMessageASM:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 56

    ; --- 1. WinHttpOpen (WinHTTP機能の初期化) ---
    lea rcx, [rel user_agent]   ; 引数1: ユーザーエージェント名
    mov rdx, 0                  ; 引数2: プロキシのタイプ(0=なし)
    xor r8, r8                  ; 引数3: プロキシ名(0)
    xor r9, r9                  ; 引数4: プロキシバイパス(0)
    mov qword [rsp+32], 0       ; 引数5(スタック): フラグ(0)
    call WinHttpOpen
    test rax, rax
    jz .recv_err_open
    mov r14, rax                ; hSessionのハンドルをr14に保存

    ; --- 2. WinHttpConnect (Discord.comへHTTPS接続) ---
    mov rcx, r14                ; 引数1: hSession
    lea rdx, [rel discord_host] ; 引数2: 接続先ドメイン名 "discord.com"
    mov r8, 443                 ; 引数3: HTTPSのポート番号
    xor r9, r9                  ; 引数4: 予約領域(0)
    call WinHttpConnect
    test rax, rax
    jz .recv_err_connect
    mov r15, rax                ; hConnectハンドルをr15に保存

    ; --- 3. WinHttpOpenRequest (GETリクエストの設定) ---
    mov rcx, r15                ; 引数1: hConnect
    lea rdx, [rel get_method]   ; 引数2: メソッド "GET"
    lea r8, [rel api_path]      ; 引数3: エンドポイント "/api/.../messages"
    lea r9, [rel http_version]  ; 引数4: バージョン "HTTP/1.1"
    mov qword [rsp+32], 0       ; 引数5: リファラー(0)          
    mov qword [rsp+40], 0       ; 引数6: Accept Type(0)          
    mov qword [rsp+48], 0x00800000 ; 引数7: WINHTTP_FLAG_SECURE (必ずセキュアなSSL通信を行う)
    call WinHttpOpenRequest
    test rax, rax
    jz .recv_err_request
    mov rbx, rax                ; hRequestハンドルをrbxに保存

    ; --- 4. WinHttpSendRequest (GETリクエストを送信) ---
    mov rcx, rbx                ; 引数1: hRequest
    lea rdx, [rel http_headers] ; 引数2: Authorizationなどのヘッダー文字群
    mov r8, -1                  ; 引数3: ヘッダー文字長 (-1にすると自動で数えてくれる)
    xor r9, r9                  ; 引数4: ペイロードなし (0)
    mov qword [rsp+32], 0       ; 引数5: オプションデータの長さ (0)
    mov qword [rsp+40], 0       ; 引数6: トータルのデータ長さ (0)
    mov qword [rsp+48], 0       ; 引数7: コンテキスト値(0)
    call WinHttpSendRequest
    test eax, eax               ; 通信成功したか(0以外が返ってきたか)チェック
    jz .recv_err_send

    ; --- 5. WinHttpReceiveResponse (サーバーからの返答を受信) ---
    mov rcx, rbx
    xor rdx, rdx
    call WinHttpReceiveResponse
    test eax, eax
    jz .recv_err_receive

    ; --- 6. WinHttpReadData (レスポンスデータを読み取り) ---
    mov rcx, rbx                ; 引数1: hRequest
    lea rdx, [rel responseBuffer] ; 引数2: 読み取りバッファ
    mov r8, 4095                ; 引数3: 読み取りサイズ (バッファサイズ-1)
    lea r9, [rel bytesRead]     ; 引数4: 実際に読めたバイト数
    mov qword [rsp+32], 0       ; 引数5: lpOverlapped (0)
    call WinHttpReadData
    test eax, eax
    jz .recv_err_read

    ; 読み取ったデータをNull終端にして表示
    mov eax, dword [rel bytesRead]
    lea rcx, [rel responseBuffer]
    add rcx, rax
    mov byte [rcx], 0           ; Null終端

    ; 前回のレスポンスと比較
    lea rsi, [rel responseBuffer]
    lea rdi, [rel prev_response]
.compare_loop:
    mov al, byte [rsi]
    mov bl, byte [rdi]
    cmp al, bl
    jne .different
    test al, al
    jz .same
    inc rsi
    inc rdi
    jmp .compare_loop
.different:
    ; 違うので表示してコピー
    lea rcx, [rel responseBuffer]
    call printf
    ; prev_responseにコピー
    lea rsi, [rel responseBuffer]
    lea rdi, [rel prev_response]
.copy_loop:
    mov al, byte [rsi]
    mov byte [rdi], al
    test al, al
    jz .copy_done
    inc rsi
    inc rdi
    jmp .copy_loop
.copy_done:
    jmp .after_display
.same:
    ; 同じなので表示しない
.after_display:

; --- 終了処理 (各種メモリハンドルのお掃除) ---
.recv_cleanup:
    test rbx, rbx
    jz .recv_clean_connect
    mov rcx, rbx
    call WinHttpCloseHandle
.recv_clean_connect:
    test r15, r15
    jz .recv_clean_session
    mov rcx, r15
    call WinHttpCloseHandle
.recv_clean_session:
    test r14, r14
    jz .recv_end
    mov rcx, r14
    call WinHttpCloseHandle
    jmp .recv_end

; --- エラーダイアログ出力処理 ---
.recv_err_open:
    lea r12, [rel msg_open]
    jmp .recv_print_err
.recv_err_connect:
    lea r12, [rel msg_connect]
    jmp .recv_cleanup
.recv_err_request:
    lea r12, [rel msg_request]
    jmp .recv_cleanup
.recv_err_send:
    lea r12, [rel msg_send]
    jmp .recv_cleanup
.recv_err_receive:
    lea r12, [rel msg_receive]
    jmp .recv_cleanup
.recv_err_read:
    lea r12, [rel msg_read]
    jmp .recv_cleanup

.recv_print_err:
    call GetLastError           ; なぜ失敗したのかのエラーコードを取得(EAXに入る)
    mov r8d, eax                ; 引数3: エラーコード
    mov rdx, r12                ; 引数2: 失敗した関数名
    lea rcx, [rel fmt_error]    ; 引数1: フォーマット文字
    call printf
    jmp .recv_cleanup

.recv_end:
    ; レジスタをスタックから順番に復元
    add rsp, 56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    mov rsp, rbp
    pop rbp
    ret


; ---------------------------------------------------------------------------------
; WebSocketConnect: Discord GatewayにWebSocket接続
; ---------------------------------------------------------------------------------
WebSocketConnectFunc:
    push rbp
    mov rbp, rsp
    sub rsp, 80         ; スタックスペース (16バイトアライン: push rbp(8) + 80 = 88, 不可)
                        ; push rbp で RSP-8, sub rsp,80 で RSP-88 → 88は8の倍数だが16の倍数でない
                        ; call命令でRSP-8されるので、関数開始時RSPは16アライン-8
                        ; push rbp で -16アライン, sub rsp, 80 → 80は16の倍数 → OK
    
    ; Step 1: Create WinHTTP session
    lea rcx, [rel user_agent]   ; USER_AGENT
    xor edx, edx                ; proxy type = 0
    xor r8, r8                  ; proxy name = NULL
    xor r9, r9                  ; proxy bypass = NULL
    mov qword [rsp+32], 0       ; flags = 0
    call WinHttpOpen
    test rax, rax
    jnz ws_step1_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step1_msg]
    call printf
    jmp ws_connect_error
ws_step1_ok:
    mov [rel hinternet], rax    ; Save hInternet
    
    ; Step 2: Connect to gateway.discord.gg:443
    mov rcx, [rel hinternet]
    lea rdx, [rel gateway_host] ; "gateway.discord.gg" (正しいGatewayホスト)
    mov r8d, 443                ; HTTPS port
    xor r9, r9                  ; reserved = 0
    call WinHttpConnect
    test rax, rax
    jnz ws_step2_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step2_msg]
    call printf
    jmp ws_connect_error
ws_step2_ok:
    mov [rel hconnect], rax     ; Save hConnect
    
    ; Step 3: Create WebSocket upgrade request (GET /?v=10&encoding=json)
    mov rcx, [rel hconnect]
    lea rdx, [rel get_method]   ; "GET"
    lea r8, [rel ws_path]       ; "/?v=10&encoding=json"
    lea r9, [rel http_version]  ; "HTTP/1.1"
    mov qword [rsp+32], 0       ; referrer = NULL
    mov qword [rsp+40], 0       ; accept types = NULL
    mov qword [rsp+48], 0x00800000 ; WINHTTP_FLAG_SECURE
    call WinHttpOpenRequest
    test rax, rax
    jnz ws_step3_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step3_msg]
    call printf
    jmp ws_connect_error
ws_step3_ok:
    mov [rel wrequest], rax     ; Save hRequest
    
    ; Step 4: WinHttpSetOption - WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET (114)
    ; これがないとWebSocketアップグレードが行われない
    ; このオプションはフラグ型なので lpBuffer=NULL, dwBufferLength=0 で呼ぶ
    mov rcx, [rel wrequest]           ; hRequest
    mov edx, 114                      ; WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET
    xor r8, r8                        ; lpBuffer = NULL
    xor r9, r9                        ; dwBufferLength = 0
    call WinHttpSetOption
    test eax, eax
    jnz ws_step4_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step4_msg]
    call printf
    jmp ws_connect_error
ws_step4_ok:
    
    ; Step 5: Add Authorization headers
    mov rcx, [rel wrequest]
    lea rdx, [rel ws_auth_header]
    mov r8d, -1                 ; ヘッダー長 = 自動計算
    mov r9d, 0x20000000         ; WINHTTP_ADDREQ_FLAG_ADD
    call WinHttpAddRequestHeaders
    test eax, eax
    jnz ws_step5_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step5_msg]
    call printf
    jmp ws_connect_error
ws_step5_ok:
    
    ; Step 6: Send request (全7引数)
    mov rcx, [rel wrequest]     ; hRequest
    xor rdx, rdx                ; lpszHeaders = NULL (追加ヘッダーなし)
    xor r8, r8                  ; dwHeadersLength = 0
    xor r9, r9                  ; lpOptional = NULL (ボディなし)
    mov qword [rsp+32], 0       ; dwOptionalLength = 0
    mov qword [rsp+40], 0       ; dwTotalLength = 0
    mov qword [rsp+48], 0       ; dwContext = 0
    call WinHttpSendRequest
    test eax, eax
    jnz ws_step6_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step6_msg]
    call printf
    jmp ws_connect_error
ws_step6_ok:
    
    ; Step 7: Receive response
    mov rcx, [rel wrequest]     ; hRequest
    xor rdx, rdx                ; lpReserved = NULL
    call WinHttpReceiveResponse
    test eax, eax
    jnz ws_step7_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step7_msg]
    call printf
    jmp ws_connect_error
ws_step7_ok:
    
    ; Step 8: Complete WebSocket upgrade
    mov rcx, [rel wrequest]     ; hRequest
    xor rdx, rdx                ; pContext = NULL
    call WinHttpWebSocketCompleteUpgrade
    test rax, rax
    jnz ws_step8_ok
    call GetLastError
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_step8_msg]
    call printf
    jmp ws_connect_error
ws_step8_ok:
    mov [rel ws_handle], rax
    
    ; HTTPリクエストハンドルは不要になったのでクローズ
    mov rcx, [rel wrequest]
    call WinHttpCloseHandle
    
    mov rax, 1          ; Success
    jmp ws_connect_done
    
ws_connect_error:
    xor rax, rax        ; Failure
    
ws_connect_done:
    add rsp, 80
    pop rbp
    ret


; ---------------------------------------------------------------------------------
; SendIdentify: IDENTIFYペイロードを構築してWebSocket経由で送信
; WinHTTP WebSocket APIはフレーミングを自動で行うので、
; 生のJSONテキストをそのまま渡す
; ---------------------------------------------------------------------------------
SendIdentifyFunc:
    push rbp
    mov rbp, rsp
    push rdi
    push rsi
    sub rsp, 48         ; シャドウスペース + スタックアライン
    
    ; ws_send_buf に IDENTIFY JSON を構築
    ; Part 1: '{"op":2,"d":{"token":"'
    lea rdi, [rel ws_send_buf]
    lea rsi, [rel identify_json]
.copy_id1:
    lodsb
    test al, al
    jz .id1_done
    stosb
    jmp .copy_id1
.id1_done:
    
    ; Part 2: Bot Token ("Authorization: Bot TOKEN" からトークン部分だけ抽出)
    lea rsi, [rel bot_token_raw]
    add rsi, bot_token_offset    ; "Authorization: Bot " をスキップ
.copy_token:
    lodsb
    test al, al
    jz .token_done
    cmp al, '"'                  ; トークン内に引用符があれば停止
    je .token_done
    stosb
    jmp .copy_token
.token_done:
    
    ; Part 3: '","properties":{...}}'
    lea rsi, [rel identify_json2]
.copy_id2:
    lodsb
    test al, al
    jz .id2_done
    stosb
    jmp .copy_id2
.id2_done:
    
    mov byte [rdi], 0            ; Null終端（安全のため）
    
    ; 長さを計算
    lea rax, [rel ws_send_buf]
    sub rdi, rax                 ; rdi = 総バイト数
    
    ; WinHttpWebSocketSend で送信（フレーミングはAPIが自動で行う）
    ; WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE = 0x2
    mov rcx, [rel ws_handle]     ; hWebSocket
    mov edx, 2                   ; eBufferType = UTF8_MESSAGE (テキスト)
    lea r8, [rel ws_send_buf]    ; pvBuffer = JSONデータ
    mov r9, rdi                  ; dwBufferLength = データ長
    call WinHttpWebSocketSend
    
    add rsp, 48
    pop rsi
    pop rdi
    pop rbp
    ret


; ---------------------------------------------------------------------------------
; SendHeartbeat: Heartbeat (op:1) を送信
; ---------------------------------------------------------------------------------
SendHeartbeatFunc:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    
    mov rcx, [rel ws_handle]     ; hWebSocket
    mov edx, 2                   ; eBufferType = UTF8_MESSAGE
    lea r8, [rel heartbeat_json] ; pvBuffer
    mov r9d, heartbeat_json_len  ; dwBufferLength
    call WinHttpWebSocketSend
    
    add rsp, 48
    pop rbp
    ret


; ---------------------------------------------------------------------------------
; WebSocketEventLoop: イベントループ
; WinHTTP WebSocket APIは既にデフレームされた生データを返すので、
; 手動でWebSocketフレームヘッダーを解析する必要はない
; ---------------------------------------------------------------------------------
WebSocketEventLoopFunc:
    push rbp
    mov rbp, rsp
    sub rsp, 48         ; シャドウスペース + ws_buffer_type用
    
event_loop_start:
    ; 受信バッファをクリア
    lea rdx, [rel ws_recv_buf]
    mov byte [rdx], 0
    
    ; WinHttpWebSocketReceive:
    ;   rcx = hWebSocket
    ;   rdx = pvBuffer
    ;   r8  = dwBufferLength
    ;   r9  = pdwBytesRead
    ;   [rsp+32] = peBufferType
    ; 戻り値: ERROR_SUCCESS (0) = 成功、非0 = エラー
    mov rcx, [rel ws_handle]
    lea rdx, [rel ws_recv_buf]
    mov r8d, 8191                ; バッファサイズ - 1 (Null終端用)
    lea r9, [rel received_len]
    lea rax, [rel ws_buffer_type]
    mov qword [rsp+32], rax      ; peBufferType pointer
    call WinHttpWebSocketReceive
    
    ; 戻り値チェック: 0 = 成功
    test eax, eax
    jnz event_loop_error
    
    ; 受信データをNull終端
    mov eax, [rel received_len]
    lea rcx, [rel ws_recv_buf]
    mov byte [rcx + rax], 0
    
    ; バッファタイプをチェック
    mov eax, [rel ws_buffer_type]
    ; WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE = 0x4
    cmp eax, 4
    je event_close
    
    ; テキストメッセージ (UTF8_MESSAGE=2 or UTF8_FRAGMENT=3) を処理
    ; WinHTTPはデフレームされた生JSONを返す
    call ParseEventFunc
    jmp event_loop_start
    
event_close:
    ; サーバーが接続をクローズした旨を表示
    lea rcx, [rel msg_ws_closed]
    call printf
    ; WebSocketを正常クローズ
    mov rcx, [rel ws_handle]     ; hWebSocket
    mov edx, 1000                ; usStatus = 1000 (正常終了)
    xor r8, r8                   ; pvReason = NULL
    xor r9, r9                   ; dwReasonLength = 0
    call WinHttpWebSocketClose
    
    add rsp, 48
    pop rbp
    ret
    
event_loop_error:
    ; エラーコードはWinHttpWebSocketReceiveの戻り値(eax)に入っている
    mov r8d, eax
    lea rcx, [rel fmt_error]
    lea rdx, [rel ws_recv_error_msg]
    call printf
    jmp event_close


; ---------------------------------------------------------------------------------
; ParseEvent: 受信したJSONをパースしてイベントを処理
; WinHTTPが返すのは生のJSONテキスト（フレームヘッダーなし）
; Discord Gateway opcodes:
;   op:10 = Hello → Heartbeat + IDENTIFY を送る
;   op:11 = Heartbeat ACK
;   op:0  = Dispatch (MESSAGE_CREATE等)
;   op:1  = Heartbeat要求 → Heartbeatを送る
;   op:9  = Invalid Session
;   op:7  = Reconnect
; ---------------------------------------------------------------------------------
ParseEventFunc:
    push rbp
    mov rbp, rsp
    sub rsp, 48
    
    ; 受信したJSONをそのまま表示（デバッグ用）
    lea rcx, [rel msg_ws_raw]
    lea rdx, [rel ws_recv_buf]
    call printf
    
    ; opコードを探す: "op": の直後の数値
    ; まず "op" を検索
    lea rsi, [rel ws_recv_buf]
.find_op:
    mov al, byte [rsi]
    test al, al
    jz .parse_content_check       ; opが見つからない場合
    cmp al, '"'
    jne .find_op_next
    ; "op" かチェック
    cmp byte [rsi+1], 'o'
    jne .find_op_next
    cmp byte [rsi+2], 'p'
    jne .find_op_next
    cmp byte [rsi+3], '"'
    jne .find_op_next
    ; "op" を見つけた → 値を読む
    add rsi, 4                    ; '"op"' をスキップ
    ; ':' をスキップ
.skip_op_colon:
    mov al, byte [rsi]
    cmp al, ':'
    je .found_op_colon
    test al, al
    jz .parse_content_check
    inc rsi
    jmp .skip_op_colon
.found_op_colon:
    inc rsi                       ; ':' をスキップ
    ; スペースをスキップ
.skip_op_space:
    cmp byte [rsi], ' '
    jne .read_op_value
    inc rsi
    jmp .skip_op_space
.read_op_value:
    ; 数値を読む (1桁 or 2桁: 0-11)
    movzx eax, byte [rsi]
    sub al, '0'                   ; ASCII → 数値
    cmp byte [rsi+1], '0'
    jb .op_single_digit
    cmp byte [rsi+1], '9'
    ja .op_single_digit
    ; 2桁の数値
    imul eax, 10
    movzx ecx, byte [rsi+1]
    sub cl, '0'
    add eax, ecx
.op_single_digit:
    ; eax = opcode
    cmp eax, 10
    je .handle_hello              ; op:10 = Hello
    cmp eax, 11
    je .handle_heartbeat_ack      ; op:11 = Heartbeat ACK
    cmp eax, 1
    je .handle_heartbeat_req      ; op:1 = Heartbeat要求
    cmp eax, 0
    je .handle_dispatch           ; op:0 = Dispatch
    jmp parse_done                ; その他は無視
    
.find_op_next:
    inc rsi
    jmp .find_op

.handle_hello:
    ; op:10 Hello → Heartbeatを送信してからIDENTIFYを送信
    lea rcx, [rel msg_ws_hello]
    call printf
    call SendHeartbeatFunc
    call SendIdentifyFunc
    lea rcx, [rel msg_ws_identify_sent]
    call printf
    jmp parse_done

.handle_heartbeat_ack:
    lea rcx, [rel msg_ws_heartbeat_ack]
    call printf
    jmp parse_done

.handle_heartbeat_req:
    ; サーバーからのHeartbeat要求 → Heartbeatを送信
    call SendHeartbeatFunc
    jmp parse_done

.handle_dispatch:
    ; op:0 = Dispatch (MESSAGE_CREATE等)
    ; "content" フィールドを探す
.parse_content_check:
    call find_json_field
    test rax, rax
    jz parse_done
    
    ; メッセージを表示
    lea rcx, [rel msg_received_format]
    mov rdx, rax
    call printf
    
parse_done:
    add rsp, 48
    pop rbp
    ret
    
; Helper: JSONから "content" フィールドの値を見つける
; 入力: なし（ws_recv_bufを直接参照）
; 出力: rax = 値の文字列ポインタ、見つからなければ 0
find_json_field:
    push rbp
    mov rbp, rsp
    push rsi
    push rdi
    
    lea rsi, [rel ws_recv_buf]   ; フレームヘッダーなし
find_content_loop:
    mov al, byte [rsi]
    cmp al, 0
    je find_content_fail
    cmp al, '"'
    jne find_content_next
    ; 引用符を見つけた - "content" かチェック
    push rsi                     ; 現在位置を保存
    inc rsi
    lea rdi, [rel content_str]
    mov rcx, 7                   ; strlen("content") = 7
    repe cmpsb
    je find_content_found
    pop rsi                      ; 位置を復元
    jmp find_content_next
find_content_found:
    add rsp, 8                   ; pushしたrsiを破棄
    ; "content" の後に ":"  があるはず → スキップ
    ; rsi は "content" の直後を指している
    ; ":"value" or ": "value" のパターンを処理
.skip_colon:
    mov al, byte [rsi]
    cmp al, ':'
    je .found_colon
    cmp al, '"'
    je .found_colon              ; コロンなしの異常ケースは引用符で停止
    cmp al, 0
    je find_content_fail
    inc rsi
    jmp .skip_colon
.found_colon:
    inc rsi                      ; ':' をスキップ
.skip_space:
    mov al, byte [rsi]
    cmp al, ' '
    jne .skip_space_done
    inc rsi
    jmp .skip_space
.skip_space_done:
    ; 次は '"' のはず
    cmp al, '"'
    jne find_content_fail
    inc rsi                      ; 開き引用符をスキップ
    mov rax, rsi                 ; 値の先頭を返す
    jmp find_content_done
find_content_next:
    inc rsi
    jmp find_content_loop
    
find_content_fail:
    xor rax, rax
find_content_done:
    pop rdi
    pop rsi
    pop rbp
    ret
