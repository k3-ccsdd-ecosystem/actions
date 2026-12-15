# actions

CCSDD エコシステムの CI 部品（GitHub Actions の composite action）。

雛形（template-spec、template-fe、template-be、template-infra）と、雛形から作った製品リポジトリの CI は、雛形の種類によらない検査と、infra の IaC とデプロイの手順を、このリポジトリの部品を 40 桁のコミット SHA で固定して呼ぶ。検査の規則（完了条件、配布物の照合）は core の gate-checker と配布スクリプトが持ち、部品はそれを呼ぶだけ。エコシステムの機能の仕様は core の [機能仕様書](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/reference/ecosystem/functions.md) にあり、この README は機能 ID で参照する（部品の共有は F5-6）。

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
| `pr-body` | 実装の PR の本文（Issue の ID の継承） | `pr-body` | F2-5 | fe、be、infra |
| `close-issues` | 既定のブランチ以外へマージした PR の本文の closing keywords の Issue を閉じる | `close-issues` | F1-6 | fe、be |
| `terraform-check` | IaC の静的検査（整形、backend なしの初期化と検証、tflint） | `iac-check` | F9-6 | infra |
| `terraform-plan` | 環境ごとの plan と、要約（件数とアドレス）の Summary と PR への表示 | `plan` | F9-6 | infra |
| `terraform-apply` | 1 つの環境の plan のファイルを作って apply する | `apply` | F9-7 | infra |
| `terraform-output` | 1 つの環境の秘密でない IaC の出力（公開の URL）を読み、後の job へ渡す | `outputs` | F9-7 | infra |
| `ssm-parameter-env` | SSM Parameter Store の SecureString を復号して読み、値を伏せて後の step の環境変数に入れる | `plan`、`apply` | F9-6、F9-7 | infra |
| `build-node` | 入力記録で固定した fe か be のコミットのビルドと、配布物の artifact | `build-fe`、`build-be` | F9-7 | infra |
| `deploy-static-s3` | fe の artifact の S3 への同期と、CloudFront の無効化 | `deploy-fe` | F9-7 | infra |
| `deploy-ec2-ssm` | be の artifact の、Run Command での EC2 への配置と再起動 | `deploy-be` | F9-7 | infra |
| `smoke` | 疎通の確認の表の行ごとの状態コード | `smoke` | F9-8 | infra |

- 部品の名前は、呼び出す job の名前と同じ。job の名前は ruleset の必須のステータスチェックの名前で、部品を使っても変わらない。infra の部品は例外で、呼び出す job の名前は表の列のとおり（core の段階 8 の設計で決めた job の名前）
- 技術スタックごとの検査（コードの検査、E2E、契約の検証、BE の起動）は、雛形ごとの CI に置き、部品にしない
- デプロイの部品は、FE を S3 と CloudFront、BE を EC2 に AWS Systems Manager で配置する型だけを持つ。ほかの型は Issue で足す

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
- `pr-body` は、PR を出す先が Issue のラベルの作業ブランチ `stage-<n>` でなく、リモートに `stage-<n>` があるときは、その先端を取り出して gate-checker の `--defs-root` に渡す（ID の定義も読む）。製品の gate-checker が `--defs-root` を持たないときは渡さず、警告を出す

### infra の部品

infra の部品は AWS の認証をしない。`id-token: write`、`environment`、AWS の認証（`aws-actions/configure-aws-credentials` でロールを引き受ける）は呼び出し側の job に置く。どの部品も、製品の infra リポジトリの checkout（`persist-credentials: false`）を呼び出し側に求める。

#### 認証情報と第三者のコード

- 認証情報のある job（`id-token: write`、AWS の認証、secret、environment のどれかを持つ job）で動く部品は、製品のコードとその依存（npm パッケージの install スクリプトを含む）を実行しない。実行するのは、40 桁の SHA で固定した action、Terraform（provider は `.terraform.lock.hcl` の hash で固定）、AWS CLI、curl だけ
- 製品の fe と be のビルド（`npm ci`、`npm run build`）は `build-node` だけが行い、`build-node` を呼ぶ job は `permissions: contents: read` だけにして、environment、`id-token: write`、AWS の認証、secret を持たせない。配布物は artifact でデプロイの job へ渡す
- 理由: `id-token: write` の job では、run の step から OIDC のトークンを取り直してロールを引き受けられるため、環境変数を消すだけでは依存のスクリプトから認証情報を守れない
- `terraform-plan` は PR のブランチの Terraform のコードを plan 用のロールで動かす。呼び出し側の `if` で、同じリポジトリのブランチからの PR に限る

#### 前提

- `build-node` が取り出す製品の fe と be のリポジトリは公開（呼び出し側の `github.token` で取り出す）
- `build-node` は ubuntu-latest（x86_64）の runner で依存を入れる。BE のインスタンスの CPU の種類が違うと、ネイティブの依存を含む配布物は動かない

| 部品 | 入力（既定） | 出力 | 権限 | 認証 |
|---|---|---|---|---|
| `terraform-check` | `root`（`.`）、`terraform-version`（`1.14.7`）、`tflint-version`（`v0.66.0`）、`github-token`（空）、`expect-environment`（空） | `environments` | `contents: read` | 要らない |
| `terraform-plan` | `root`、`environments`（空は全環境）、`state-bucket`、`github-token`（空はコメントしない）、`terraform-version` | `changed` | `contents: read`、`id-token: write`、`pull-requests: write` | plan 用のロール |
| `terraform-apply` | `root`、`environment`（必須）、`state-bucket`（必須）、`terraform-version` | なし | `contents: read`、`id-token: write` | apply 用のロール |
| `terraform-output` | `root`、`environment`（必須）、`state-bucket`（必須）、`names`（必須）、`terraform-version` | `values`（JSON） | `contents: read`、`id-token: write` | plan 用のロール |
| `ssm-parameter-env` | `parameter-name`（必須）、`env-name`（必須）、`region`（空は認証の step のリージョン） | なし（環境変数） | `contents: read`、`id-token: write` | 呼び出す job のロール |
| `build-node` | `root`、`inputs-record`（`docs/07-nfr/inputs.md`）、`input-id`（必須）、`name`（必須）、`package`（必須。`build-output` か `app`）、`build-directory`（`dist`）、`build-env`（空）、`node-version`（`24`）、`retention-days`（`1`） | `repository`、`commit`、`artifact` | `contents: read` だけ | しない（決まり） |
| `deploy-static-s3` | `root`、`environment`（必須）、`state-bucket`（必須）、`commit`（必須）、`artifact-prefix`（`fe`）、`bucket-output`（`fe_bucket_name`）、`distribution-output`（`fe_distribution_id`）、`terraform-version` | `commit`、`invalidation-id` | `contents: read`、`id-token: write` | apply 用のロール |
| `deploy-ec2-ssm` | `root`、`environment`（必須）、`state-bucket`（必須）、`commit`（必須）、`artifact-prefix`（`be`）、`instance-output`（`be_instance_id`）、`artifact-bucket-output`（`be_artifact_bucket_name`）、`app-directory`（`/opt/app`）、`service`（`app`）、`timeout-seconds`（`600`）、`terraform-version` | `commit`、`command-id` | `contents: read`、`id-token: write` | apply 用のロール |
| `smoke` | `root`、`environment`（必須）、`state-bucket`（必須）、`table`（`docs/08-infra/environments.md`）、`stage-branch`（`stage-8`）、`attempts`（`10`）、`interval-seconds`（`15`）、`terraform-version` | `result` | `contents: read`、`id-token: write` | plan 用のロール |

- 環境は `envs/<環境>/` のうち `*.tf` を持つディレクトリ。環境が無ければ、`terraform-check` と `terraform-plan` は検査せずに合格する（雛形の状態）
- `terraform-check` は、`modules/<モジュール>/` と `observability/<モジュール>/`（監視の SaaS のリソース。core の段階 9 の設計）を、整形の検査と、モジュールごとの tflint（同じ形）にかける。`observability/` が無ければ `modules/` だけを検査する
- `ssm-parameter-env` は、AWS の認証の step の後に置き、SecureString（種類が違えばエラー）を `--with-decryption` で読み、値を `::add-mask::` で伏せてから `GITHUB_ENV` に `<env-name>=<値>` を書く。後の step（Terraform を動かす部品を含む）がその環境変数を読む。値は 1 行に限り（複数行と空はエラー）、ログに出さない。読めないときは、AWS CLI のエラー出力（ロールの ARN とアカウント ID を含む）を出さず、エラーのコードから名前の問題か権限の問題かを示す。ロールに要る権限は、パラメータの `ssm:GetParameter`（鍵が AWS 管理の鍵でなければ `kms:Decrypt` も）
- `state-bucket` には、呼び出し側が secret（`TF_STATE_BUCKET`）を渡す。部品は init の `-backend-config=bucket=...` に渡し、ログでは伏せる
- `terraform-plan` は plan の全文を実行のログに出し、Summary と PR のコメントには操作（追加・変更・削除・置き換え）とアドレスだけを出す。値は出さない。PR のコメントは、前の実行のコメントを書き換える
- `terraform-check` の `expect-environment` は、手入力の環境の名前を、environment を参照する job の前に確かめるために使う（存在しない名前の environment を参照すると、GitHub は保護の無い environment を作る）
- `build-node` は、入力記録の「固定する参照先」の表から `input-id` の行のリポジトリとコミットを読んでビルドし、配布物を artifact `<name>-<コミット>` に上げる（`.git` と `.env` 系を含めない）。デプロイの部品は、ビルドの job の出力 `commit` を受け取り、同じ名前の artifact を取り出す
- ロールバック（前に成功した実行の再実行）は Re-run all jobs で行う。ビルドの job からやり直すため、artifact の保持期限（既定 1 日）を過ぎていても動く
- `terraform-output` は、伏せた値を含む job の出力が後の job に渡らないため、秘密でない値（公開の URL）だけに使う。デプロイの部品は、バケット名・配信の ID・インスタンスの ID を同じ step の中で読んで使い、ログで伏せる。IaC の出力の名前は infra の構成規約（`CLAUDE.md`）にある
- `deploy-ec2-ssm` は SSH を使わない。配布物を S3 に置き、Run Command（`AWS-RunShellScript`。コマンドの 1 行目を `#!/bin/sh` にする）で `<app-directory>/releases/<コミット>/` に展開し、`<app-directory>/current` を向け替えて systemd のユニット `<service>` を再起動する。インスタンスに要るもの（SSM Agent、AWS CLI、Node.js、配布物のバケットの読み取り、ユニット）は製品の IaC が作る
- `smoke` は、見出しに「疎通の確認」を含む節の最初の表（列: 確認、URL の出力、パス、期待する応答）の行ごとに、出力の URL とパスへ GET を送り、期待する応答の先頭の 3 桁の状態コードと比べる。パスのセルは、バッククォートで囲んだ部分があればその中身を、無ければ全角の「（」より前を読む（代表 API の行の `` `/todos`（API-1） `` は `/todos`）。表は、リモートに `stage-branch` があればその先端の `table` から、無ければ取り出した `root` の `table` から読む

## 4. 版の上げ方

1. このリポジトリでブランチを切って部品を直し、PR を作る。CI（`check-actions`）の合格を確かめてマージする
2. 部品を使う雛形で、部品の SHA を 1 のマージでできた main のコミットの SHA に置き換える PR を作り、雛形の CI の合格を確かめてマージする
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
