# 支持作者

Google Play 提供三種可重複購買的消耗型一次性商品。不提供徽章、主題或其他數位回饋，不會自動續訂。

| 產品 ID | 規劃價格 | 名稱 |
|---|---|---|
| `support_tip_50` | TWD 50 | 一杯茶，一份繼續開發的動力 |
| `support_tip_300` | TWD 300 | 為作者加點油 |
| `support_tip_1000` | TWD 1,000 | 成為開發路上的暖心後盾 |

## 設定

在套件名稱 `com.fluttering13.terpsichore` 對應的 Play Console App 建立上述商品，各自建立「購買」選項（例如 ID `buy`），設定價格、販售地區並啟用。App 使用產品 ID 查詢，不使用購買選項 ID。請讓每個商品保有與目前 Billing Library 相容的購買選項。

預設建置使用上述三個產品 ID。若 Console 使用不同 ID，修改 `config/support.example.json` 的 `SUPPORT_TIP_50_PRODUCT_ID`、`SUPPORT_TIP_300_PRODUCT_ID`、`SUPPORT_TIP_1000_PRODUCT_ID`，並執行：

```powershell
flutter build appbundle --dart-define-from-file=config/support.example.json
```

價格完全來自 Google Play 的 `ProductDetails.price`，不使用 ID 中的數字當售價。未設定 ID 或查無商品時，該按鈕停用。部分商品未啟用不會阻擋其他可購買商品。設定不含金鑰，不要將服務帳戶或金流密鑰放入 App。

## 付款流程

App 啟動訂閱購買事件，離開支持頁後仍處理付款。使用 `buyConsumable(autoConsume: false)`；收到裝置端成功結果後完成 acknowledgement，再消耗交易，成功後顯示感謝並允許再次支持。等待、取消、錯誤與未知商品不會顯示付款成功。同一執行期間以 purchase token 排除重複成功通知，事件循序處理。

付款確認或消耗失敗時顯示重試入口。重新連線和 App 啟動會查詢未消耗交易，再嘗試處理；已消耗的支持不會恢復成收藏品。沒有恢復收藏按鈕，也沒有付費主題。

目前僅採用官方 Flutter 套件的裝置端結果，尚未加入後端 purchase token 驗證、RTDN 或跨裝置交易紀錄。若未來加入付費權益，須另行規劃伺服器驗證與退款撤權。

## 真機驗收

將簽署的 AAB 上傳內部測試，將測試帳號加入測試名單及 License testing，再從 Play 測試連結安裝。確認使用測試付款方式。逐項測試三商品的價格、成功、取消、延遲付款、失敗重試、離開頁面後完成付款，以及同一商品再次購買。模擬測試通過不代表真實 Google Play 交易已驗證。

## 外部支持

`SUPPORT_DISTRIBUTION=direct` 用於自行發行 APK，顯示綠界與 Buy Me a Coffee 公開連結。只開啟瀏覽器，不以返回 App 當作付款成功。

Play 版本預設隱藏外部入口；`SUPPORT_PLAY_ECPAY_ALLOWED` 與 `SUPPORT_PLAY_COFFEE_ALLOWED` 只控制 UI，不代表取得任何外部付款方案資格。未確認適用條件前維持 false。

- https://pub.dev/packages/in_app_purchase
- https://developer.android.com/google/play/billing/test
- https://support.google.com/googleplay/android-developer/answer/9858738