# 企业微信家校沟通收录 · 交付材料

> 项目：学员沟通台账 + 企微会话内容存档接入
> 状态：方案与报价草案（2026-12-06），甲方名称待填

## 目录说明

| 文件 | 用途 | 对外 |
|---|---|---|
| `wecom_communication_ledger_plan.md` | 技术方案：需求、选型、数据模型、同步与解密、权限合规 | 内部 |
| `wecom_communication_ledger_quote.md` | 内部报价：含人天、单价、市场参考、底价与议价备注 | 内部，勿外发 |
| `wecom_communication_ledger_quote_client.md` | 对外报价（B）：仅新增范围，阶段打包价 20,800 | 对外 |
| `old_contract_settlement_confirmation.md` | 对外结算单（A）：原合同尾款 10,000 + 4,800 | 对外 |
| `interaction_remediation_checklist.md` | A 的附件：项目上线验收确认单 | 对外 |
| `发送话术_先A后B.md` | 两封邮件/微信话术与发送顺序 | 内部 |
| `exports/` | 生成的 PDF 与打包 zip | 对外（zip） |

## 发送顺序

1. 先发 **A（结算单 + 交互整改确认单）**，签回后先结 10,000。
2. P0 验收后结 4,800。
3. A 闭环、10,000 到账后，再发 **B（新增范围报价 20,800）**。

A 的独立性条款已经写明：新增报价是否接受，不影响 A 的付款义务。

## exports 内容

- `A_既有合同验收与尾款结算确认单.pdf`
- `项目上线验收确认单.pdf`（用于收 10,000 元）
- `B_企微家校沟通新增范围报价方案.pdf`
- `wecom_quote_package_A_then_B.zip`（按 A → 附件 → B 打包）

## 更新方式

改完 Markdown 后重新生成 HTML / PDF：

    bundle exec ruby docs/wecom_delivery/build_pdf.rb docs/wecom_delivery/<file>.md tmp/<file>.html "标题"
    chromium-browser --headless=new --no-sandbox --allow-file-access-from-files \
      --no-pdf-header-footer --print-to-pdf=tmp/<file>.pdf file:///.../tmp/<file>.html

生成后把 PDF 覆盖到 `exports/`，需要时重新打 zip。

## 注意

- `wecom_communication_ledger_quote.md` 与 `发送话术_先A后B.md` 仅内部使用，不要发给甲方。
- 对外两份（A/B）均为个人收款口径：不含发票，提供收据与劳务协议；如需发票走税局自然人代开，税费由甲方承担。
- 甲方名称、签字日期在发送前补齐。
