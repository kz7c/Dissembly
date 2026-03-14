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
extern WinHttpCloseHandle   ; WinHTTP API: メモリハンドルの解放
extern GetLastError         ; Win32 API: エラーコードの取得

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
                  db "Type '!ping', or 'send <msg>'. Type 'exit' to quit.", 10, 0
    prompt        db 10, "> ", 0
    prompt_len    equ $ - prompt - 1
    
    msg_unknown   db "[ASM Module] Unknown command.", 10, 0
    fmt_success   db "[ASM Network] HTTPS Req Sent. Message delivered! (Status OK)", 10, 0
    fmt_error     db "[ASM Error] Failed at %s, Error Code: %d", 10, 0

    ; 外部ファイルからの設定情報の読み込み (.env.inc)
    %include ".env.inc"

    ; --- WinHTTP 通信用定数 (UTF-16 ワイド文字) ---
    declare_utf16 user_agent,   "DiscordAsm/1.0"
    declare_utf16 discord_host, "discord.com"
    declare_utf16 post_method,  "POST"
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

.read_loop:
    ; --- プロンプト("> ")の表示 ---
    mov rcx, [rel hStdOut]      ; 第1引数: 出力ハンドル
    lea rdx, [rel prompt]       ; 第2引数: 出力する文字
    mov r8d, prompt_len         ; 第3引数: 文字数
    lea r9, [rel bytesWritten]  ; 第4引数: 書き込んだバイト数を受け取る変数のアドレス
    mov qword [rsp+32], 0       ; 第5引数: 予約領域(0) をスタック経由で渡す
    call WriteConsoleA          ; 文字を出力

    ; --- キーボード入力の読み取り ---
    mov rcx, [rel hStdIn]       ; 第1引数: 入力ハンドル
    lea rdx, [rel inputBuffer]  ; 第2引数: 読み取った文字を入れるバッファ
    mov r8d, 255                ; 第3引数: 最大文字数
    lea r9, [rel bytesRead]     ; 第4引数: 実際に読めた文字数を受け取る変数
    mov qword [rsp+32], 0       ; 第5引数: lpOverlapped(0)
    call ReadFile
    
    ; 読み取れたバイト数が0ならアプリを終了
    mov eax, dword [rel bytesRead]
    test eax, eax
    jz .exit_app

    ; --- 入力文字列の末尾にある改行文字(\r, \n)を取り除く処理 ---
    lea rcx, [rel inputBuffer]
    mov rdx, rcx
    add rdx, rax                ; rdx = バッファの末尾を指すようにする
.strip_loop:
    dec rdx                     ; 後ろから1文字ずつ戻る
    cmp rdx, rcx
    jl .check_exit              ; 先頭まで到達したら終了
    mov al, byte [rdx]          ; 文字を1バイト読み取る
    cmp al, 13                  ; CR (\r) か？
    je .set_null
    cmp al, 10                  ; LF (\n) か？
    je .set_null
    jmp .check_exit             ; 改行以外なら終了
.set_null:
    mov byte [rdx], 0           ; 改行文字を Null (0) に置き換える
    jmp .strip_loop

.check_exit:
    ; 入力が空（エンターだけ押された）状態なら最初に戻る
    lea rcx, [rel inputBuffer]
    mov al, byte [rcx]
    cmp al, 0
    je .read_loop

    ; "exit" と入力されたかチェックする
    cmp byte [rcx], 'e'
    jne .process_msg
    cmp byte [rcx+1], 'x'
    jne .process_msg
    cmp byte [rcx+2], 'i'
    jne .process_msg
    cmp byte [rcx+3], 't'
    jne .process_msg
    cmp byte [rcx+4], 0
    je .exit_app

.process_msg:
    ; Discordのコマンドに合致するか判定する処理を呼び出す
    call ProcessMessage
    jmp .read_loop              ; 判定が終わったらまた入力待ちに戻る

.exit_app:
    xor ecx, ecx                ; 終了コード = 0
    call ExitProcess            ; アプリを無事に終了する


; ---------------------------------------------------------------------------------
; ProcessMessage: 入力された文字を1バイトずつ判定し、返信を行うか決める
; ---------------------------------------------------------------------------------
ProcessMessage:
    push rbp
    mov rbp, rsp
    push rbx                    ; rbxを使うため、元の値を退避
    sub rsp, 8                  ; Call命令の前にスタックを16の倍数バイトにするための調整
    
    lea rbx, [rel inputBuffer]  ; rbx = 入力された文字

    ; --- "!ping" の判定 ---
    cmp byte [rbx], '!'
    jne .chk_send
    cmp byte [rbx+1], 'p'
    jne .chk_send
    cmp byte [rbx+2], 'i'
    jne .chk_send
    cmp byte [rbx+3], 'n'
    jne .chk_send
    cmp byte [rbx+4], 'g'
    jne .chk_send
    cmp byte [rbx+5], 0         ; 次がNull文字(文字列の終わり)か？
    ; jne命令は「Jump if Not Equal」の略で、前の比較命令（例：cmp）の結果が等しくない場合に指定されたラベル（.chk_send）へジャンプします。
    jne .chk_send

    ; "!ping" だった場合は、送信用JSONをセットして通信関数を呼ぶ
    lea rcx, [rel payload_pong] ; 第1引数: 送りたいPayloadのアドレス
    mov edx, payload_pong_len   ; 第2引数: Payloadの長さ
    call SendDiscordMessageASM  ; Discordへ送信！
    jmp .done

.chk_send:
    ; --- "send " の判定 ---
    cmp byte [rbx], 's'
    jne .unknown
    cmp byte [rbx+1], 'e'
    jne .unknown
    cmp byte [rbx+2], 'n'
    jne .unknown
    cmp byte [rbx+3], 'd'
    jne .unknown
    cmp byte [rbx+4], ' '
    jne .unknown
    cmp byte [rbx+5], '-'
    jne .unknown
    cmp byte [rbx+6], 'm'
    jne .unknown
    cmp byte [rbx+7], ' '
    jne .unknown

    ; "send " に一致した場合、続く文字列をJSONに動的結合して送信
    lea rsi, [rbx+8]            ; rsi = 入力されたメッセージ本文の先頭ポインタ
    lea rdi, [rel dyn_payload]  ; rdi = 動的ペイロードの書き込み先

    ; 1. json_prefix ('{"content": "') をコピー
    lea r8, [rel json_prefix]
    mov r9d, json_prefix_len
.copy_prefix:
    mov al, byte [r8]
    mov byte [rdi], al
    inc r8
    inc rdi
    dec r9d
    jnz .copy_prefix

    ; 2. ユーザーの入力メッセージをコピー
.copy_msg:
    mov al, byte [rsi]
    test al, al                 ; Null文字（終端）か？
    jz .copy_suffix_start
    mov byte [rdi], al
    inc rsi
    inc rdi
    jmp .copy_msg

.copy_suffix_start:
    ; 3. json_suffix ('"}') をコピー
    lea r8, [rel json_suffix]
    mov r9d, json_suffix_len
.copy_suffix:
    mov al, byte [r8]
    mov byte [rdi], al
    inc r8
    inc rdi
    dec r9d
    jnz .copy_suffix

    ; Null文字を付加（必須ではないが安全のため）
    mov byte [rdi], 0

    ; 送信用引数のセット
    lea rcx, [rel dyn_payload]  ; 第1引数: ペイロードのアドレス
    lea rdx, [rel dyn_payload]
    sub rdi, rdx                ; rdi = (現在のアドレス - 先頭アドレス) = ペイロードの長さ
    mov rdx, rdi                ; 第2引数: 長さ
    
    call SendDiscordMessageASM
    jmp .done

.unknown:
    ; どのコマンドにも合致しなかった時
    lea rcx, [rel msg_unknown]
    call printf

.done:
    ;終了処理 (スタックを元に戻す)
    add rsp, 8
    pop rbx
    mov rsp, rbp
    pop rbp
    ret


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
    jz .err_open
    mov r14, rax                ; hSessionのハンドルをr14に保存

    ; --- 2. WinHttpConnect (Discord.comへHTTPS接続) ---
    mov rcx, r14                ; 引数1: hSession
    lea rdx, [rel discord_host] ; 引数2: 接続先ドメイン名 "discord.com"
    mov r8, 443                 ; 引数3: HTTPSのポート番号
    xor r9, r9                  ; 引数4: 予約領域(0)
    call WinHttpConnect
    test rax, rax
    jz .err_connect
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
    jz .err_request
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
    jz .err_send

    ; --- 5. WinHttpReceiveResponse (サーバーからの返答を受信) ---
    mov rcx, rbx
    xor rdx, rdx
    call WinHttpReceiveResponse

    ; 成功を画面に出力
    lea rcx, [rel fmt_success]
    call printf

; --- 終了処理 (各種メモリハンドルのお掃除) ---
.cleanup:
    test rbx, rbx
    jz .clean_connect
    mov rcx, rbx
    call WinHttpCloseHandle
.clean_connect:
    test r15, r15
    jz .clean_session
    mov rcx, r15
    call WinHttpCloseHandle
.clean_session:
    test r14, r14
    jz .end
    mov rcx, r14
    call WinHttpCloseHandle
    jmp .end

; --- エラーダイアログ出力処理 ---
.err_open:
    lea r12, [rel msg_open]
    jmp .print_err
.err_connect:
    lea r12, [rel msg_connect]
    jmp .cleanup
.err_request:
    lea r12, [rel msg_request]
    jmp .cleanup
.err_send:
    lea r12, [rel msg_send]
    jmp .cleanup

.print_err:
    call GetLastError           ; なぜ失敗したのかのエラーコードを取得(EAXに入る)
    mov r8d, eax                ; 引数3: エラーコード
    mov rdx, r12                ; 引数2: 失敗した関数名
    lea rcx, [rel fmt_error]    ; 引数1: フォーマット文字
    call printf
    jmp .cleanup

.end:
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
