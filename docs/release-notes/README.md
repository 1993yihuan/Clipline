# 发布说明模板

每个版本一个文件：`docs/release-notes/<tag>.md`，只写这一版新增或改进了什么。

```markdown
## 新增与改进

- 中文条目一
- 中文条目二

## What's New & Improved

- English entry one
- English entry two
```

规则：

- 只有这两个小节，顺序固定，中文在前，英文在后；每条中文都有一条英文与之对应，条数必须相同。
- 只写用户看得见的功能与体验变化。内部测试数字、提交哈希、构建号、CI 与流程报告都不写进来。
- 修复也算「新增与改进」，写在同一个列表里，不另开小节。
- 下载与安装只由 `scripts/release-notes.sh` 在正文末尾补一句，并链接到该 tag 的 README；不要在正文里贴 Gatekeeper 或权限教程。
- 发布工作流在打包之前运行 `./scripts/release-notes.sh "$GITHUB_REF_NAME"`。文件缺失、小节缺失或顺序不对、多出小节、小节外有文字、某节没有条目、中英条数不一致时，发布直接失败（退出码 2，stdout 不输出半份正文），不会退回旧的安装说明。
- 尾句是脚本统一补的一句中性下载说明，只链接到该 tag 的 README，不提具体附件名与机型，以免将当前的打包布局写死进历史版本说明。

自动检查能做到的与做不到的：

- 只管结构：两个小节、顺序、每节至少一条、中英条数相同，外加一小串关键词（`个测试`、`独立复验`、`测试…通过`、`build 数字`、`sha256:`、`tests passed`、`test suite`、`all tests`）。
- 不管语义：中英是否真的一一对应、有没有被换个说法的内部报告混进来、功能是否属于这一版，都要人读。发布前请人工过一遍 `docs/release-notes/<tag>.md`。

## 生效范围

发布工作流从所打 tag 的那次提交里读对应版本的说明文件，所以文件必须跟着代码一起提交，缺文件或格式不对都会让发布在打包前失败。修改这些源文件不会自动更新已有的 Release 正文：历史版本要改，得另行授权后单独更新。

格式自检：`./scripts/test-release-notes.sh`（已接入 CI 与 Release 工作流）。项数随版本数增长：`docs/release-notes` 下每版正文各 1 项，加正确样例 4 项与 8 个拒绝用例。

## 发版节奏

采用两步发版流程，避免发版时重复触发 CI：

1. **功能合入与 CI 验证**：功能或修复代码先合并/推送到 `main`，触发 `CI · main` 并确认绿灯通过。
2. **独立发版提交与打 tag**：发版时单独提交一条仅修改根目录 `VERSION` 与 `docs/release-notes/<tag>.md` 的发版 commit，并打上对应的 `<tag>`（如 `v0.0.3`）推送；`ci.yml` 在 `on.push` 下通过 `paths-ignore` 忽略 `VERSION` 与 `docs/release-notes/**`，自动跳过重复 `CI`，仅触发 1 条 `Release · <tag>` 流水线（PR 改动发布说明仍会触发 CI 格式校验）。
