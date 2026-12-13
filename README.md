# actions

CCSDD エコシステムの CI 部品（GitHub Actions の composite action）。

雛形（template-spec、template-fe、template-be）と、雛形から作った製品リポジトリの CI は、雛形の種類によらない検査を、このリポジトリの部品を 40 桁のコミット SHA で固定して呼ぶ。検査の規則（完了条件、配布物の照合）は core の gate-checker と配布スクリプトが持ち、部品はそれを呼ぶだけ。エコシステムの機能の仕様は core の [機能仕様書](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/reference/ecosystem/functions.md) にあり、この README は機能 ID で参照する（部品の共有は F5-6）。

この README の構成（初めて読むときは 1 から順に）:

1. 部品の一覧
2. 部品の呼び出し方
3. 部品ごとの入力と呼び出し側が持つもの
4. 版の上げ方
5. 未実装の部品
6. このリポジトリの CI
7. リポジトリの設定
8. ライセンス

## 1. 部品の一覧

| 部品 | 検査すること | 呼び出す job の名前 | 機能 ID | 使う雛形 |
|---|---|---|---|---|
| `core-lock` | 配布物（`.ccsdd/` と `.claude/`）が `core.lock` と一致する | `core-lock` | F5-3 | spec、fe、be |
| `gate-check` | PR ごと・main への push ごとの成果物と判定記録 | `gate-check` | F3-5 | spec、fe、be |
| `stage-issues` | 判定の PR で、段階の実装の Issue がすべて閉じている | `stage-issues` | F3-5 | fe、be |
| `pr-body` | 実装の PR の本文（Issue の ID の継承） | `pr-body` | F2-5 | fe、be |
| `close-issues` | 既定のブランチ以外へマージした PR の本文の closing keywords の Issue を閉じる | `close-issues` | F1-6 | fe、be |

- 部品の名前は、呼び出す job の名前と同じ。job の名前は ruleset の必須のステータスチェックの名前で、部品を使っても変わらない
- 技術スタックごとの検査（コードの検査、E2E、契約の検証、BE の起動）は、雛形ごとの CI に置き、部品にしない

## 2. 部品の呼び出し方

job の step で、部品を `k3-ccsdd-ecosystem/actions/<部品名>@<40 桁のコミット SHA>` で呼ぶ。

```yaml
jobs:
  gate-check:
    name: gate-check
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
          persist-credentials: false
      - uses: k3-ccsdd-ecosystem/actions/gate-check@<40 桁のコミット SHA>
```

- SHA は、このリポジトリの main にあるコミットのもの。タグとブランチ名では参照しない
- 1 つのリポジトリの中の部品は、すべて同じ SHA で参照する
- トリガー（`on`）、権限（`permissions`）、job の名前と条件（`if`）、リポジトリの checkout は、composite action には書けないため、呼び出し側の workflow が持つ（3 の表）

## 3. 部品ごとの入力と呼び出し側が持つもの

| 部品 | 入力 | トリガー | 権限 | job の `if` | checkout |
|---|---|---|---|---|---|
| `core-lock` | `type`（省略可。fe・be は種類を渡す。spec は省略）、`root`（既定 `product`） | `pull_request`、main への `push` | `contents: read` | なし | `path: product`、`persist-credentials: false` |
| `gate-check` | `root`（既定 `.`） | `pull_request`、main への `push` | `contents: read` | なし | `fetch-depth: 0`、`persist-credentials: false` |
| `stage-issues` | `github-token`（必須） | `pull_request`、main への `push` | `contents: read`、`issues: read` | `github.event_name == 'pull_request' && startsWith(github.head_ref, 'stage-')` | 要らない |
| `pr-body` | `github-token`（必須）、`root`（既定 `.`） | `pull_request`（`opened`、`edited`、`reopened`、`synchronize`） | `contents: read`、`issues: read` | `startsWith(github.head_ref, 'issue-')` | `persist-credentials: false` |
| `close-issues` | `github-token`（必須） | `pull_request`（`closed`） | `contents: read`、`issues: write` | `github.event.pull_request.merged && github.event.pull_request.base.ref != github.event.repository.default_branch` | 要らない |

- `github-token` には、呼び出し側が `${{ github.token }}` を渡す。トークンの権限は呼び出し側の `permissions` で決まる
- `root` は製品のリポジトリの取り出し先（作業ディレクトリからの相対パス）。`core-lock` は配布元の core を作業ディレクトリの `core` に取り出すため、製品のリポジトリを `core` と別の場所（既定 `product`）に取り出す
- 部品は Node.js 24 を用意してから、製品のリポジトリの `.ccsdd/gate-checker/` と、`core.lock` のコミットの core の配布スクリプトを呼ぶ

## 4. 版の上げ方

1. このリポジトリでブランチを切って部品を直し、PR を作る。CI（`check-actions`）の合格を確かめてマージする
2. 3 つの雛形で、部品の SHA を 1 のマージでできた main のコミットの SHA に置き換える PR を作り、雛形の CI の合格を確かめてマージする
3. 作った製品リポジトリへは、雛形の README の「core への追従」で届く（CI の定義は雛形から写すファイル）

- 手順の詳細と確かめ方は、core の [core の保守](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/how-to/maintain.md) の「CI の部品の更新」にある
- 部品が新しい gate-checker か配布スクリプトの動き（オプションなど）を使うときは、先に core を変えて雛形へ配ってから、2 を行う

## 5. 未実装の部品

次の部品は、エコシステムの役割として予定しているが、まだ無い。

| 部品 | 役割 | 今の扱い |
|---|---|---|
| CI 上の AI レビュー | PR の成果物とコードを CI の中で AI がレビューする（F3-3） | レビューは製品リポジトリの Claude Code の subagent が行う |
| 更新 bot | skills-vendored の上流の skill の更新を見つけて PR にする | 人が skills-vendored で更新を確かめる（F5-5） |
| 依存監査 | 依存ライブラリの既知の脆弱性を検査する | 部品は無い |

## 6. このリポジトリの CI

PR ごとと main への push ごとに、job `check-actions` が `scripts/check-actions.sh` を実行する。手元でも、リポジトリのルートで `bash scripts/check-actions.sh` を実行すると同じ検査になる。

| 検査 | 不合格になるとき |
|---|---|
| 部品の形 | `<部品名>/action.yml` が無い。`runs.using` が `composite` ではない。`name` が部品名と違う。`description` が無い |
| 版の固定 | 部品と `.github/workflows/` の `uses:` が、40 桁のコミット SHA で固定されていない |

- 部品の動きは、このリポジトリでは試さない。部品の版を上げる雛形の PR（4 の 2）で、雛形の CI が新しい部品で検査を実行して確かめる

## 7. リポジトリの設定

main の ruleset と、secret scanning と push protection は、リポジトリの設定でファイルからは効かない。所有者（リポジトリの管理者）が、このリポジトリのクローンのルートで 1 回だけ適用する（core の L233、L234、L268）。

| 設定 | 内容 |
|---|---|
| ruleset `main`（`.github/rulesets/main.json`） | main の削除と force push の禁止、PR の必須（承認の件数 0）、必須のステータスチェック `check-actions`、bypass なし |
| secret scanning と push protection | 秘密情報を含む push を GitHub が拒否する。公開リポジトリでは GitHub Secret Protection なしで使える |

```bash
gh api -X POST repos/k3-ccsdd-ecosystem/actions/rulesets --input .github/rulesets/main.json
gh api repos/k3-ccsdd-ecosystem/actions/rulesets --jq '.[].name'   # main が出る
gh api -X PATCH repos/k3-ccsdd-ecosystem/actions -f 'security_and_analysis[secret_scanning][status]=enabled' -f 'security_and_analysis[secret_scanning_push_protection][status]=enabled' --jq '.security_and_analysis | [.secret_scanning.status, .secret_scanning_push_protection.status]'   # ["enabled","enabled"] が出る
```

- 適用の後は、main への変更は「版の上げ方」の 1 のとおり、ブランチと PR で行う（main への直接の push は拒否される）
- job `check-actions` の名前を変えるときは、`main.json` も直して適用し直す。直さないと、どの PR もマージできなくなる

## 8. ライセンス

MIT（[LICENSE](./LICENSE)）。core と雛形と同じ。
