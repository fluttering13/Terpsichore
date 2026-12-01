# Terpsichore

<p align="center">
  <img src="asset/logo.png" alt="Terpsichore logo" width="80%" />
</p>

Terpsichore 是一款為舞者設計的 Flutter 練習工具，將影片跟跳、A/B 動作比較、音樂分軌與循環練習整合在同一個 App。所有媒體處理與 AI 音軌分離都在裝置本機完成，適合排舞、拆動作、校正節拍及反覆練習指定段落。

## 主要功能

### 學習模式

- 匯入本機舞蹈影片作為參考畫面 A。
- 視需要開啟前鏡頭 B，即時比對自己的動作；B 預設關閉。
- 調整播放速度、精準拖曳時間軸。
- 自訂循環起點與終點，支援重複播放及每輪休息倒數。
- 一鍵回到目前循環範圍的開頭。
- 透過兩次標記校正第一個八拍，顯示目前是第幾個八、第幾拍。
- 以八拍快速選取循環段落，再用時間軸細調。
- 錄製並保存自己的 B 畫面；錄影輸出選項已預留後續 A+B 合成功能。

### A+B 分析

- 同時載入參考影片 A 與自己的影片 B。
- 分別設定兩支影片的裁切範圍、播放速度與鏡像方向。
- 一鍵 AI 對齊：A、B 並行分析姿勢，固定 A 的裁切與速度，搜尋 B 的起點與播放速度；保留 B 選定終點，速度最高支援 4x。
- 在設定中調整 B 起點搜尋範圍，預設為選定片段長度的 ±10%，不使用固定秒數。
- 自動追蹤主要人物，每個採樣影格只推論一次，不進行旋轉重試或事後補跑。
- 隨時顯示或隱藏骨架 overlay，檢查倒立、遮擋或多人交錯時的偵測效果。
- 自訂骨架採樣 FPS（自動或 6／8／12／15／24／30 FPS），平衡分析速度與快速動作的細節。
- 調整 Median 平滑時間窗口（0–1 秒，預設 0.5 秒），也可關閉平滑以比較原始骨架。
- 使用共用時間軸同步播放、暫停與定位。
- 切換上下或左右排列，並可鎖定畫面方向。
- 音源可選 A、B、自訂音檔或靜音；只擷取選定片段，不必保留整段聲音。
- 自訂音源可更換音檔、調整擷取區間與時間軸位置，並透過共同播放預覽同步效果。
- 輸出 A+B 並排影片，或只輸出 B。
- 自訂輸出資料夾，輸出後可保存到媒體庫或分享至其他 App。

Android 使用 ML Kit Accurate STREAM；非 Android 原生平台接入 Thunder INT8 串流式追蹤。目前實機驗證以 Android 為主，iOS 尚待驗證，Web 不支援此推論路徑。AI 結果是對齊建議，倒立、遮擋與多人交錯仍可能追錯人物，建議先查看骨架與同步播放，再手動微調。測試方式與限制見 [姿勢分析對照報告](docs/pose-stream-final-20260918.md)。

### 純音樂練習

- 匯入音訊或影片，直接使用原聲進行練習。
- 使用 AI 在本機分離六種聲部：鼓、貝斯、人聲、吉他、鋼琴及其他聲音。
- 自由多選聲部並建立練習混音。
- 循環練習期間可直接點亮或關閉各聲部，切換時保留播放位置與循環設定。
- 顯示共用時間軸上的對齊多軌波形，方便從振幅峰值判斷重拍位置。
- 點擊或拖曳任一波形即可定位；播放頭與循環範圍會同步顯示於所有音軌。
- 支援播放速度、循環範圍、重複播放、休息倒數及一鍵回到循環開頭。
- 波形與混音結果會快取，後續載入不必重複處理。

### 平台影片下載

- 第五個功能頁支援 YouTube、Instagram、Facebook、Threads 公開影片連結。
- 按「貼上連結」會讀取剪貼簿並解析；也可以手動貼上後按「解析影片」。
- 先確認可存取，再列出來源實際提供的解析度、FPS、位元率與預估大小；可選擇畫質後下載。
- 自動合併分離影音，提供進度、取消和儲存位置；Android 10 以上存到 `Download/Terpsichore`。
- 私人、需登入、年齡驗證、平台拒絕存取、網路與儲存問題會顯示提示。
- 目前僅支援 Android；下載時請保持 App 開啟。詳細限制及測試方法見 [平台影片下載](docs/platform-video-download.md)。

### 練習專案

三種模式都能保存目前狀態並於下次繼續：

- 為專案命名、更新、重新命名或刪除。
- 載入後恢復媒體來源、播放位置及模式相關設定，並保持暫停。
- 學習模式保存循環、速度、八拍校正、鏡頭與錄影輸出選項。
- A+B 分析保存兩支影片的裁切、速度、鏡像、版面及輸出設定。
- 純音樂練習保存聲部選擇、分軌結果、波形、速度及循環設定。
- 專案影片會複製到 App 管理的文件目錄，避免系統清除暫存來源後無法載入。

## 本機處理與隱私

- 影片合成、音訊準備、混音與 AI 六軌分離都在裝置本機執行。
- 媒體不會為了分析或分離而上傳到伺服器。
- AI 對齊、3D Pose 與六軌分離模型均隨安裝包提供，不需使用者另外下載；首次使用會在本機準備模型檔案。
- 六軌分離模型約 136 MB，3D 模型約 126 MB；分離需要較多記憶體與處理時間，實際速度取決於裝置效能及音樂長度。

## 技術架構

- Flutter / Dart
- `video_player`：影片播放與定位
- `just_audio`：音訊播放
- FFmpeg：影片輸出、音訊轉換與多聲部混音
- ONNX Runtime：裝置端 AI 音軌分離
- Camera：前鏡頭預覽與錄影
- DDD 風格的功能邊界，將核心規則、Flutter UI 與平台實作分離

```text
lib/
  core/
    learning_mode/          # 循環、休息與八拍規則
    ab_analysis/            # 雙軌裁切、速度與輸出規則
    music_practice/         # 聲部選擇與音樂循環規則
    saved_projects/         # 共用練習專案資料模型
    shared_video_playback/  # 共用影片值物件
  entrypoints/mobile/       # Flutter 畫面與 UI 元件
  infrastructure/          # 媒體、相機、FFmpeg、ONNX、播放器與本機儲存
```

更完整的邊界說明請參考 [`docs/architecture.md`](docs/architecture.md)，平台權限與裝置需求請參考 [`docs/platform-setup.md`](docs/platform-setup.md)。

## 開發環境

- Flutter SDK（以 `pubspec.yaml` 指定的 Dart SDK 範圍為準）
- Android `minSdk 24` 或以上
- iOS 16.0 或以上
- 真機測試建議保留足夠儲存空間與至少約 1.1 GB 可用記憶體供 AI 分離使用

## 執行專案

```sh
flutter pub get
flutter run
```

執行檢查與測試：

```sh
flutter analyze
flutter test
```

建立 Android Debug APK：

```sh
flutter build apk --debug
```

輸出位置：`build/app/outputs/flutter-apk/app-debug.apk`

## 舞者筆記

舞者筆記可用來整理排舞與舞蹈練習重點。每則筆記可加入標籤、一般筆記條目及多支影片；條目可設定標題、語音輸入，也能長按拖曳重新排序或移到影片群組。影片條目可標記起點與終點、播放指定片段，並設定封面。編輯中的草稿會自動保留，意外離開後可以繼續編輯；筆記也支援 ZIP 匯出與匯入備份。

語音輸入使用隨 App 套件提供的 Sherpa-ONNX 模型，不需另外下載。中文介面使用中英混合辨識模型，英文介面使用英文模型；中文辨識文字會轉為繁體中文。錄音時會顯示即時波形，方便確認麥克風正在收音。

### Dance notes

Use Dance notes to organize choreography and practice details. A note can include tags, general entries, and multiple videos. Give each entry a title, dictate its text, and long press to reorder it or move it into a video group. Video entries can mark a start and end time, play the selected segment, and use a chosen frame as the cover. Drafts are saved automatically so you can continue after leaving unexpectedly. Export or import notes with a ZIP backup.

Dictation uses Sherpa-ONNX models bundled with the app, so no model download is needed. The Chinese interface selects a Chinese and English mixed model, while the English interface selects an English-only model. Chinese recognition is converted to Traditional Chinese. A live waveform shows microphone input while recording.
## 權限

Android 需要相機、麥克風及網路權限；iOS 需要相機、麥克風及照片圖庫用途說明。檔案選擇透過系統選擇器進行，不要求廣泛的儲存空間權限。詳細設定請見 [`docs/platform-setup.md`](docs/platform-setup.md)。

## 測試

目前測試涵蓋：

- 學習模式循環與休息決策
- 八拍校正及時間區間換算
- A+B 共用時間軸與速度換算
- 音樂聲部選擇與循環規則
- 波形振幅取樣與時間位置
- 練習專案序列化
- Dialog 生命週期與主要操作流程

## 授權與第三方元件

Terpsichore 專案程式碼採用 **GNU General Public License v3.0 or later**（`GPL-3.0-or-later`）授權。你可以依照 GPL v3 或自由軟體基金會發布的任何更新版本使用、研究、修改與散布本專案；散布修改版本時也必須依 GPL 提供相應原始碼與授權聲明。完整條款請見 [`LICENSE`](LICENSE)。

Copyright © 2026 Terpsichore contributors.

第三方套件、FFmpeg 元件及 AI 模型不因本專案採用 GPL 而改變其原有授權；它們仍分別依各自的授權條款使用，相關授權文字保留於 App、套件及原始碼中。
