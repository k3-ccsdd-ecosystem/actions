# actions

CCSDD エコシステムの CI 部品（GitHub Actions の composite action）。

雛形（template-spec、template-fe、template-be、template-infra、template-app）と、雛形から作った製品リポジトリの CI は、雛形の種類によらない検査と、infra の IaC とデプロイの手順を、このリポジトリの部品を 40 桁のコミット SHA で固定して呼ぶ。検査の規則（完了条件、配布物の照合）は core の gate-checker と配布スクリプトが持ち、部品はそれを呼ぶだけ。エコシステムの機能の仕様は core の [機能仕様書](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/reference/ecosystem/functions.md) にあり、この README は機能 ID で参照する（部品の共有は F5-6）。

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
| `core-lock` | 配布物（`.ccsdd/` と `.claude/`）が `core.lock` と一致する | `core-lock` | F5-3 | spec、fe、be、infra、app |
| `gate-check` | PR ごと・main への push ごとの成果物と判定記録 | `gate-check` | F3-5 | spec、fe、be、infra、app |
| `stage-issues` | 判定の PR で、段階の実装の Issue がすべて閉じている | `stage-issues` | F3-5 | fe、be、infra、app |
| `pr-body` | 実装の PR の本文（Issue の ID の継承） | `pr-body` | F2-5 | fe、be、infra、app |
| `close-issues` | 既定のブランチ以外へマージした PR の本文の closing keywords の Issue を閉じる | `close-issues` | F1-6 | fe、be、infra、app |
| `terraform-check` | IaC の静的検査（整形、backend なしの初期化と検証、tflint） | `iac-check` | F9-6 | infra |
| `terraform-plan` | 環境ごとの plan と、要約（件数とアドレス、置き換えの理由の属性の名前）の Summary と PR への表示、変更のある環境の一覧 | `plan` | F9-6 | infra |
| `terraform-apply` | 1 つの環境の plan のファイルを作って apply する | `apply` | F9-7 | infra |
| `terraform-output` | 1 つの環境の秘密でない IaC の出力（公開の URL）を読み、後の job へ渡す | `outputs` | F9-7 | infra |
| `ssm-parameter-env` | SSM Parameter Store の SecureString を復号して読み、値を伏せて後の step の環境変数に入れる | `plan`、`apply` | F9-6、F9-7 | infra |
| `build-node` | 入力記録で固定した fe か be のコミットのビルドと、配布物の artifact | `build-fe`、`build-be` | F9-7 | infra |
| `deploy-static-s3` | fe の artifact の S3 への同期と、CloudFront の無効化 | `deploy-fe` | F9-7 | infra |
| `deploy-ec2-ssm` | be の artifact の、Run Command での EC2 への配置と再起動 | `deploy-be` | F9-7 | infra |
| `smoke` | 疎通の確認の表の行ごとの状態コード | `smoke` | F9-8 | infra |
| `k6-run` | 段階 10 の試験のスクリプトの決まりと負荷の上限（検査のモード）、k6 での試験の実行と結果の行（実行のモード） | `check`、`run` | F9-10 | infra |
| `newrelic-nrql` | 負荷試験の SLI の実測（NRQL を NerdGraph で実行し、合格の条件と比べる） | `sli` | F9-10 | infra |
| `trivy-scan` | 段階 11 の脆弱性スキャン（IaC の設定と、稼働中の fe・be の lock ファイルの既知の脆弱性を Trivy で検査し、結果の行を出す） | `security-scan` | F9-11 | infra |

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
| `core-lock` | `type`（省略可。fe・be・infra・app は種類を渡す。spec は省略）、`root`（既定 `product`） | `pull_request`、main への `push` | `contents: read` | なし | `path: product`、`persist-credentials: false` |
| `gate-check` | `root`（既定 `.`） | `pull_request`、main への `push` | `contents: read` | なし | `fetch-depth: 0`、`persist-credentials: false` |
| `stage-issues` | `github-token`（必須） | `pull_request`、main への `push` | `contents: read`、`issues: read` | `github.event_name == 'pull_request' && startsWith(github.head_ref, 'stage-')` | 要らない |
| `pr-body` | `github-token`（必須）、`root`（既定 `.`） | `pull_request`（`opened`、`edited`、`reopened`、`synchronize`） | `contents: read`、`issues: read` | `startsWith(github.head_ref, 'issue-')` | `persist-credentials: false` |
| `close-issues` | `github-token`（必須） | `pull_request`（`closed`） | `contents: read`、`issues: write` | `github.event.pull_request.merged && github.event.pull_request.base.ref != github.event.repository.default_branch` | 要らない |

- `github-token` には、呼び出し側が `${{ github.token }}` を渡す。トークンの権限は呼び出し側の `permissions` で決まる
- `root` は製品のリポジトリの取り出し先（作業ディレクトリからの相対パス）。`core-lock` は配布元の core を作業ディレクトリの `core` に取り出すため、製品のリポジトリを `core` と別の場所（既定 `product`）に取り出す
- 部品は Node.js 24 を用意してから、製品のリポジトリの `.ccsdd/gate-checker/` と、`core.lock` のコミットの core の配布スクリプトを呼ぶ
- `pr-body` は、PR を出す先が Issue のラベルの作業ブランチ `stage-<n>` でなく、リモートに `stage-<n>` があるときは、その先端を取り出して gate-checker の `--defs-root` に渡す（ID の定義も読む）。製品の gate-checker が `--defs-root` を持たないときは渡さず、警告を出す
- `pr-body` は、実装の Issue のコメントのうち、書き手の `authorAssociation` が `OWNER`、`MEMBER`、`COLLABORATOR` のどれかのものの本文にある `#<番号>` の Issue をすべて読み、gate-checker の `--request-issues` に渡す（読めない番号は渡さず、警告を出す）。どれが依頼の取り込みの行かは gate-checker が決める。製品の gate-checker が `--request-issues` を持たないときは渡さず、警告を出す

### infra の部品

infra の部品は AWS の認証をしない。`id-token: write`、`environment`、AWS の認証（`aws-actions/configure-aws-credentials` でロールを引き受ける）は呼び出し側の job に置く。どの部品も、製品の infra リポジトリの checkout（`persist-credentials: false`）を呼び出し側に求める。

#### 認証情報と第三者のコード

- 認証情報のある job（`id-token: write`、AWS の認証、secret、environment のどれかを持つ job）で動く部品は、製品のコードとその依存（npm パッケージの install スクリプトを含む）を実行しない。実行するのは、40 桁の SHA で固定した action、Terraform（provider は `.terraform.lock.hcl` の hash で固定）、AWS CLI、curl、jq だけ
- 製品の fe と be のビルド（`npm ci`、`npm run build`）は `build-node` だけが行い、`build-node` を呼ぶ job は `permissions: contents: read` だけにして、environment、`id-token: write`、AWS の認証、secret を持たせない。配布物は artifact でデプロイの job へ渡す
- 段階 10 の試験のスクリプト（製品の k6 の JavaScript）は `k6-run` だけが動かす（`k6 inspect` も初期化のコードを実行する）。`k6-run` を呼ぶ job（`check`、`run`）は `build-node` と同じく `permissions: contents: read` だけにする。`newrelic-nrql` は curl と jq だけを使い、製品のスクリプトを動かさない
- ブラウザのシナリオ（`k6/browser` で画面を開くスクリプト）では、`run` の job のブラウザが、FE の画面と、その画面が読むスクリプト（ブラウザエージェントなど）を実行する。ブラウザは runner のイメージの Google Chrome（`/opt/google/chrome/chrome`）で、サンドボックスを外さない（`no-sandbox` を渡さない）。Chrome のバイナリは、k6 と違い、`k6-run` が SHA-256 を確かめない（runner のイメージが入れたものを使う）
- 段階 11 の脆弱性スキャンの Trivy は `trivy-scan` だけが動かす。`trivy-scan` を呼ぶ job（`security-scan`）も `permissions: contents: read` だけにし、認証情報のある job で呼ばない。Trivy は外部の第三者のバイナリで、実行のたびに脆弱性の DB と検査の規則の束を取得するため（2026-03 の供給網の事故では、Trivy の action が runner の認証情報を盗んだ。「段階 11 の脆弱性スキャンの部品」）
- 理由: `id-token: write` の job では、run の step から OIDC のトークンを取り直してロールを引き受けられるため、環境変数を消すだけでは依存のスクリプトから認証情報を守れない
- `terraform-plan` は PR のブランチの Terraform のコードを plan 用のロールで動かす。呼び出し側の `if` で、同じリポジトリのブランチからの PR に限る

#### 前提

- `build-node` が取り出す製品の fe と be のリポジトリは公開（呼び出し側の `github.token` で取り出す）
- `build-node` は ubuntu-latest（x86_64）の runner で依存を入れる。BE のインスタンスの CPU の種類が違うと、ネイティブの依存を含む配布物は動かない

| 部品 | 入力（既定） | 出力 | 権限 | 認証 |
|---|---|---|---|---|
| `terraform-check` | `root`（`.`）、`terraform-version`（`1.14.7`）、`tflint-version`（`v0.66.0`）、`github-token`（空）、`expect-environment`（空） | `environments` | `contents: read` | 要らない |
| `terraform-plan` | `root`、`environments`（空は全環境）、`state-bucket`、`github-token`（空はコメントしない）、`terraform-version` | `changed`、`changed-environments`（JSON 配列） | `contents: read`、`id-token: write`、`pull-requests: write` | plan 用のロール |
| `terraform-apply` | `root`、`environment`（必須）、`state-bucket`（必須）、`terraform-version` | なし | `contents: read`、`id-token: write` | apply 用のロール |
| `terraform-output` | `root`、`environment`（必須）、`state-bucket`（必須）、`names`（必須）、`terraform-version` | `values`（JSON） | `contents: read`、`id-token: write` | plan 用のロール |
| `ssm-parameter-env` | `parameter-name`（必須）、`env-name`（必須）、`region`（空は認証の step のリージョン） | なし（環境変数） | `contents: read`、`id-token: write` | 呼び出す job のロール |
| `build-node` | `root`、`inputs-record`（`docs/07-nfr/inputs.md`）、`input-id`（必須）、`name`（必須）、`package`（必須。`build-output` か `app`）、`build-directory`（`dist`）、`build-env`（空）、`node-version`（`24`）、`retention-days`（`1`） | `repository`、`commit`、`artifact` | `contents: read` だけ | しない（決まり） |
| `deploy-static-s3` | `root`、`environment`（必須）、`state-bucket`（必須）、`commit`（必須）、`artifact-prefix`（`fe`）、`bucket-output`（`fe_bucket_name`）、`distribution-output`（`fe_distribution_id`）、`terraform-version` | `commit`、`invalidation-id` | `contents: read`、`id-token: write` | apply 用のロール |
| `deploy-ec2-ssm` | `root`、`environment`（必須）、`state-bucket`（必須）、`commit`（必須）、`artifact-prefix`（`be`）、`instance-output`（`be_instance_id`）、`artifact-bucket-output`（`be_artifact_bucket_name`）、`app-directory`（`/opt/app`）、`service`（`app`）、`timeout-seconds`（`600`）、`terraform-version` | `commit`、`command-id` | `contents: read`、`id-token: write` | apply 用のロール |
| `smoke` | `root`、`environment`（必須）、`state-bucket`（必須）、`table`（`docs/08-infra/environments.md`）、`stage-branch`（`stage-8`）、`attempts`（`10`）、`interval-seconds`（`15`）、`terraform-version` | `result` | `contents: read`、`id-token: write` | plan 用のロール |
| `k6-run` | `mode`（必須。`check` か `run`）、`test`（必須。`integration` か `load`）、`scenario`（空。`load` の `TST` の ID）、`root`、`directory`（`docs/10-system-test`）、`stage-branch`（`stage-10`）、`ref`（空）、`fe-url`・`be-url`（空。`run` では必須）、`run-id`（`<run_id>-<run_attempt>`）、`fe-input-id`（`6-4`）、`be-input-id`（`4-5`）、`k6-version`（`2.4.0`）、`k6-sha256`（その版の値） | `ref`、`violations`、`max-vus`、`total-seconds`、`scenarios`、`nrql-query`、`nrql-count-query`、`nrql-condition`、`nrql-resources`、`result`、`result-line`、`exit-code`、`start-ms`、`end-ms`、`requests`、`fe-commit`、`be-commit` | `contents: read` だけ | しない（決まり） |
| `newrelic-nrql` | `region`（必須。`US` か `EU`）、`query`・`count-query`・`condition`・`start-ms`・`end-ms`・`requests`（必須）、`resources`（`[]`）、`delay-seconds`（`180`）、`attempts`（`10`）、`interval-seconds`（`60`） | `result`、`value`、`count`、`result-line` | `contents: read`、`id-token: write` | plan 用のロール（`ssm-parameter-env` で User キーを読むため） |
| `trivy-scan` | `root`（`.`）、`inputs-record`（`docs/07-nfr/inputs.md`）、`fe-input-id`（`6-3`）、`be-input-id`（`5-7`）、`lock-file`（`package-lock.json`）、`git-base-url`（`https://github.com`）、`ignore-file`（`.trivyignore.yaml`）、`severity`（`HIGH,CRITICAL`）、`fail-on-findings`（`auto`）、`include-dev-deps`（`false`）、`trivy-version`（`0.77.0`）、`trivy-sha256`（その版の値） | `result`、`failed`、`total`、`result-line` | `contents: read` だけ | しない（決まり） |

- 環境は `envs/<環境>/` のうち `*.tf` を持つディレクトリ。環境が無ければ、`terraform-check` と `terraform-plan` は検査せずに合格する（雛形の状態）
- `terraform-check` は、`modules/<モジュール>/` と `observability/<モジュール>/`（監視の SaaS のリソース。core の段階 9 の設計）と `controls/<モジュール>/`（段階 11 の対策と予算アラートのリソース。core の段階 11 の設計）を、整形の検査と、モジュールごとの tflint（同じ形）にかける。`observability/` と `controls/` は、無ければ検査しない
- `ssm-parameter-env` は、AWS の認証の step の後に置き、SecureString（種類が違えばエラー）を `--with-decryption` で読み、値を `::add-mask::` で伏せてから `GITHUB_ENV` に `<env-name>=<値>` を書く。後の step（Terraform を動かす部品を含む）がその環境変数を読む。値は 1 行に限り（複数行と空はエラー）、ログに出さない。読めないときは、AWS CLI のエラー出力（ロールの ARN とアカウント ID を含む）を出さず、エラーのコードから名前の問題か権限の問題かを示す。ロールに要る権限は、パラメータの `ssm:GetParameter`（鍵が AWS 管理の鍵でなければ `kms:Decrypt` も）
- `state-bucket` には、呼び出し側が secret（`TF_STATE_BUCKET`）を渡す。部品は init の `-backend-config=bucket=...` に渡し、ログでは伏せる
- `terraform-plan` と `terraform-apply` は、Terraform（init、plan、apply）の出力を実行のログに出さない（core の L510）。出力は runner の一時ファイルに置き、artifact に上げずに消す。plan と apply は `-json`（machine-readable UI）で動かし、ログには次だけを出す。リソースの ID と属性の値は、伏せ字に頼らずに出さない
  - 変更の件数（追加・変更・削除・置き換え）
  - apply の進み具合: リソースのアドレスと操作（始めた、終えた、失敗した）
  - 診断（エラーと警告）: 重さ、要約、アドレス、ファイル名と行。`detail` と `snippet`（式の値）は出さない。要約は、6 桁以上の数字の並びと、数字と大文字を両方含む 20 字以上の英数字の並び（`A-Za-z0-9+/=_-`）を `***` に置き換え、200 字で切る。行頭の `::` と、行の中の `##[` を崩し、改行と制御文字を空白にする
  - init が失敗したときは、失敗したことと終了コード、`Error:` で始まる行（同じ伏せ方）だけ
- `terraform-plan` の Summary と PR のコメントには、件数、操作（追加・変更・削除・置き換え）とアドレス、置き換えの行の理由（`replace_paths` の属性の名前をパスごとに `.` でつないだものと `action_reason`）、変更のある出力の操作と名前だけを出す。値は出さない。PR のコメントは、前の実行のコメントを書き換える。`terraform-apply` の Summary は、同じ件数と表を出す
- `terraform-apply` は、部品 `terraform-plan` のファイル（`terraform-log.sh`、`terraform-plan.jq`）を、同じリポジトリの部品として使う
- `terraform-plan` と `terraform-apply` の plan と apply は、state のロックが取れなければ 5 分まで待つ（`-lock-timeout=5m`。core の L407）。PR の plan もロックを取り、`-lock=false` は使わない。5 分待っても取れなければ失敗する。init（バックエンドの移行をしない）と output はロックを取らないため付けない
- `terraform-plan` の出力の意味（core の L401）

  | 出力 | 値 | 数える変更 |
  |---|---|---|
  | `changed` | どれかの環境に変更があれば `true`、無ければ `false` | リソースの追加・変更・削除・置き換え |
  | `changed-environments` | 変更のある環境の名前の JSON 配列（例 `["dev"]`）。無ければ `[]` | リソースの変更に加えて、出力の追加・変更・削除 |

  - 数えないもの: plan の JSON（`terraform show -json`）の `resource_changes` の `no-op` と `read`、`output_changes` の `no-op`
  - 環境が無く plan しなかったときは、`changed` は空、`changed-environments` は `[]`
  - plan が失敗した環境は `changed-environments` に入らず、部品は失敗する
  - 出力も数えるのは、デプロイの workflow が state の出力を読むため（出力だけを足す変更も apply する）
- apply の workflow で、変更のある環境だけを apply する呼び方（job `plan` は matrix にせずに全環境を plan し、一覧が `[]` なら job `apply` は動かず承認待ちにならない）

  ```yaml
  plan:
    outputs:
      changed-environments: ${{ steps.plan.outputs.changed-environments }}
    steps:
      - id: plan
        uses: k3-ccsdd-ecosystem/actions/terraform-plan@<40 桁のコミット SHA>
        with:
          state-bucket: ${{ secrets.TF_STATE_BUCKET }}
  apply:
    needs: plan
    if: needs.plan.outputs.changed-environments != '[]'
    strategy:
      matrix:
        environment: ${{ fromJSON(needs.plan.outputs.changed-environments) }}
    environment: ${{ matrix.environment }}
  ```
- `terraform-check` の `expect-environment` は、手入力の環境の名前を、environment を参照する job の前に確かめるために使う（存在しない名前の environment を参照すると、GitHub は保護の無い environment を作る）
- `build-node` は、入力記録の「固定する参照先」の表から `input-id` の行のリポジトリとコミットを読んでビルドし、配布物を artifact `<name>-<コミット>` に上げる（`.git` と `.env` 系を含めない）。デプロイの部品は、ビルドの job の出力 `commit` を受け取り、同じ名前の artifact を取り出す
- ロールバック（前に成功した実行の再実行）は Re-run all jobs で行う。ビルドの job からやり直すため、artifact の保持期限（既定 1 日）を過ぎていても動く
- `terraform-output` は、伏せた値を含む job の出力が後の job に渡らないため、秘密でない値（公開の URL）だけに使う。デプロイの部品は、バケット名・配信の ID・インスタンスの ID を同じ step の中で読んで使い、ログで伏せる。IaC の出力の名前は infra の構成規約（`CLAUDE.md`）にある
- `deploy-ec2-ssm` は SSH を使わない。配布物を S3 に置き、Run Command（`AWS-RunShellScript`。コマンドの 1 行目を `#!/bin/sh` にする）で `<app-directory>/releases/<コミット>/` に展開し、`<app-directory>/current` を向け替えて systemd のユニット `<service>` を再起動する。インスタンスに要るもの（SSM Agent、AWS CLI、Node.js、配布物のバケットの読み取り、ユニット）は製品の IaC が作る
- `smoke` は、見出しに「疎通の確認」を含む節の最初の表（列: 確認、URL の出力、パス、期待する応答）の行ごとに、出力の URL とパスへ GET を送り、期待する応答の先頭の 3 桁の状態コードと比べる。パスのセルは、バッククォートで囲んだ部分があればその中身を、無ければ全角の「（」より前を読む（代表 API の行の `` `/todos`（API-1） `` は `/todos`）。表は、リモートに `stage-branch` があればその先端の `table` から、無ければ取り出した `root` の `table` から読む

### 段階 10 の試験の部品

`k6-run` と `newrelic-nrql` の取り決め（モード、読む文書、結果の行）と、template-infra の `system-test.yml` からの呼び方を示す。設計は core の段階 10 の決定（`docs/explanation/decisions-local.md` の L346〜L349。ブラウザのシナリオは L504）にある。

#### `k6-run` のモードと読むファイル

| モード | 呼ぶ job | 行うこと | 失敗するとき |
|---|---|---|---|
| `check` | `check`（承認の前） | 検査だけ | 検査の違反 |
| `run` | `run`（承認の後） | 同じ検査の後に k6 で試験を実行し、結果の行を出す | 検査の違反、結果が `pass` でない |

- 試験のファイルは、`ref` を渡せばそのコミット、空ならリモートの `stage-branch` の先端、無ければ取り出したコミットの `directory` から読む。`run` の job には `check` の job の出力 `ref` を渡し、承認の前に検査したファイルで試験する
- 読むファイル: `test: integration` は `integration.js`、`test: load` は `load/<scenario>.js` と `load.md`、`run` では加えて `inputs.md`（10-1 の入力記録）
- `run` の検査は、試験と同じ `fe-url`・`be-url`・`run-id` を渡して行う（スクリプトが環境変数で options を変えても、実行する options を検査する）
- `run` で結果が `pass` でなくても、出力（`start-ms`、`end-ms`、`requests` など）は残る。負荷試験の合否は SLI の実測で決めるため、`sli` の job は `run` の失敗でも動かす（「system-test.yml からの呼び方」）
- ブラウザのシナリオ: `run` は、`k6 inspect --execution-requirements` の scenario の options に `browser.type` があれば、`K6_BROWSER_EXECUTABLE_PATH=/opt/google/chrome/chrome` を k6 に渡す（k6 が PATH から先に選ぶ `/usr/bin/chromium` は Chromium の snapshot で、runner ではサンドボックスを作れずに落ちる。「実装で確かめたこと」）。`/opt/google/chrome/chrome` が無ければ、警告を出して、k6 が PATH から探したブラウザで試験する。ブラウザのシナリオでないときは、ブラウザの環境変数を渡さない
- ブラウザのシナリオの結果が `pass` でなければ、`run` は同じブラウザを `--headless --dump-dom about:blank` で起動し（30 秒で打ち切る）、stderr の末尾 40 行と終了コードをログに出す。k6 は、ブラウザが起動の途中で終わると stderr の `:ERROR:` の最初の行だけを返すため。行頭の `::` と `##[` は崩して出す

#### `k6-run` の検査

| コード | 違反 |
|---|---|
| `import` | 組み込みでないモジュール（URL、ファイル、`k6/x/` の拡張）の import、文字列の定数でない `require()`・`import()` |
| `handleSummary` | スクリプトに `handleSummary` の語がある |
| `scenarios` | シナリオが 1 つでない |
| `executor` | `load` は `constant-arrival-rate`・`shared-iterations` 以外、`integration` は `shared-iterations`・`per-vu-iterations` 以外 |
| `iterations` | `integration` の vus・iterations・maxVUs が 1 でない |
| `checks` | `checks{tst:<ID>}` に `rate==1` のしきい値が無い |
| `maxVUs` | maxVUs が同時数の上限を超える |
| `totalDuration` | totalDuration（gracefulStop を含む）が時間の上限を超える |
| `http_reqs` | `count<=<N>` と `abortOnFail: true` のしきい値が無いか、N が総リクエスト数の上限を超える |
| `limits` | `load.md` の「上限」が読めないか「未決定」 |
| `nrql` | `load.md` の scenario の行が無い、NRQL が空か `SINCE`・`UNTIL` を持つ、合格の条件の形が違う |
| `inspect` | `k6 inspect` が失敗した |

- `checks` は、`load` では scenario の ID のしきい値を、`integration` では 1 つ以上を求める。シナリオの数と executor は、`k6 inspect --execution-requirements` が省略形（`vus`・`iterations`）から作る `scenarios` で読む
- ブラウザのシナリオも同じ検査を受ける（`k6/browser` は組み込みのモジュール）。ブラウザの要求は `http_reqs` に入らないため、`http_reqs` のしきい値は `k6/http` の要求にだけ効く。ブラウザで画面を開く回数は、検査しない
- 静的な違反（`import`、`handleSummary`）があれば `k6 inspect` を動かさない。URL のモジュールは `k6 inspect` でも取得されて実行されるため
- 違反は、`::error::[<コード>] <説明>` の行と出力 `violations`（`[{"code", "message"}]`）に出る
- `load.md` は、見出し（`#` の数と番号の接頭辞は問わない）が「上限」「シナリオ」「リソース使用量」の節の最初の表を、列の名前で読む。セル全体がインラインコードなら中身を読み、セルの `\|` は `|` と読む
  - 「上限」: 列「項目」が同時数・時間・総リクエスト数の 3 行の、列「上限」。同時数と総リクエスト数は正の整数（後ろの単位の語は無視。例 `5`、`5 VU`、`1,000 回`）、時間は数と単位（`s`・`m`・`h`・`秒`・`分`・`時間`。例 `5m`、`5 分`、`1時間30分`）。かっこ以降は注記として無視する
  - 「シナリオ」: 列「ID」が scenario の行の「計測の NRQL」「件数の NRQL」「合格の条件」。出力 `nrql-query`・`nrql-count-query`・`nrql-condition` になる
  - 「リソース使用量」: 列「項目」「計測の NRQL」。出力 `nrql-resources` になる。節が無ければ `[]`

#### `k6-run` の結果の行

`run` は、ログに接頭辞 `ccsdd-result ` の 1 行の JSON を出し、同じ JSON を出力 `result-line` に入れる。

```text
ccsdd-result {"part":"k6-run","test":"integration","scenario":null,"result":"fail","exitCode":99,"ref":"<40 桁>","runId":"<run_id>-<run_attempt>","fe":"<40 桁>","be":"<40 桁>","startMs":1765782000000,"endMs":1765782001234,"k6Version":"2.4.0","failedThresholds":[{"metric":"checks{tst:TST-2}","threshold":"rate==1"}],"scenarios":[{"tst":"TST-1","result":"pass","checks":{"passes":2,"fails":0},"failedChecks":[],"requests":2,"failedRate":0,"p95Ms":1.234,"maxMs":1.5},{"tst":"TST-2","result":"fail","checks":{"passes":0,"fails":1},"failedChecks":["TST-2 BE が状態を返す"],"requests":1,"failedRate":1,"p95Ms":0.8,"maxMs":0.8}]}
```

| 項目 | 内容 |
|---|---|
| `result` | `pass`、`fail`、`error` |
| `exitCode` | k6 の終了コード |
| `ref` | 試験のファイルを読んだコミット |
| `fe`、`be` | `inputs.md` の `fe-input-id`・`be-input-id` の行のコミット |
| `startMs`、`endMs` | k6 の実行の前後の時刻（ミリ秒の Unix 時刻） |
| `failedThresholds` | 不合格のしきい値 |
| `scenarios` | `TST` ごとの合否と k6 の計測値 |

- `result`: `pass` は k6 の終了コードが 0 で全シナリオが合格。`error` は k6 の要約が無い（試験を始める前に止まった）。終了コード 99 はしきい値の不合格（`abortOnFail` での打ち切りを含む）
- `startMs`・`endMs` は、k6 の初期化と `setup`・`teardown` を含む
- `scenarios[].result`: `checks{tst:<ID>}` の `rate==1` が合格し、check が 1 つ以上あれば `pass`。シナリオは、検査で読んだ `checks{tst:<ID>}` のしきい値の ID
- `scenarios[]` の計測値: タグ `tst` が `<ID>` の `k6/http` の要求の `http_reqs`（`requests`。ブラウザの要求は入らない）、`http_req_failed` の割合（`failedRate`）、`http_req_duration` の 95 パーセンタイルと最大（ミリ秒。k6 の Trend と同じ線形補間）。`failedChecks` は、タグ `tst` が `<ID>` の check のうち不合格のものの名前
- 出力 `requests` は、`load` では scenario の `requests`（`newrelic-nrql` の `requests` に渡す）、`integration` では全シナリオの和

#### `newrelic-nrql`

- `query` と `count-query` に `SINCE <start-ms> UNTIL <end-ms>` を足して実行する。最初の問い合わせは `end-ms` の `delay-seconds` 秒後。件数が `requests` に届くまで、`interval-seconds` 秒ごとに `attempts` 回まで試す。届けば計測の値を `condition` と比べ、`resources` も同じ範囲で実行する
- 宛先は `region` で決まる（`US`: `https://api.newrelic.com/graphql`、`EU`: `https://api.eu.newrelic.com/graphql`）。User キーは環境変数 `NEW_RELIC_API_KEY`、アカウント ID は環境変数 `NEW_RELIC_ACCOUNT_ID` で受け取る
- 問い合わせの本文は、NRQL とアカウント ID を GraphQL の変数（`$id: Int!`、`$nrql: Nrql!`）にして jq で作り、ファイルから curl に渡す。キーはヘッダー `API-Key` のファイル（`curl -H @<ファイル>`）で渡し、コマンドの引数に置かない
- 本文、キー、curl の詳細な出力はログに出さない。エラーのときは、HTTP の状態と、応答の `errors[].message`（アカウント ID を `***` に置き換えたもの）だけを出す
- 値は、`results` がちょうど 1 行で、その行の数値がちょうど 1 つのときに読む（例 `count(*)` の `{"count": 120}`、`percentile(duration, 95)` の `{"percentile.duration": {"95": 0.234}}`）。値が `null` なら「値なし」。FACET と TIMESERIES の NRQL は読めない
- HTTP の 429 と 5xx と届かないときは、件数の問い合わせの 1 回として数えて試し直す。ほかの HTTP の状態と GraphQL の `errors` は `error` で止める

```text
ccsdd-result {"part":"newrelic-nrql","result":"pass","reason":null,"value":0.234,"condition":"<=0.5","count":120,"requests":118,"attempts":2,"startMs":1765782000000,"endMs":1765782062000,"resources":[{"name":"BE の CPU","value":12.5}]}
```

| 項目 | 内容 |
|---|---|
| `result` | `pass`、`fail`、`unmeasured`、`error` |
| `reason` | `unmeasured`・`error` の理由（ほかは `null`） |
| `value` | 計測の NRQL の値 |
| `count` | 最後に読んだ件数 |
| `attempts` | 件数の問い合わせの回数 |
| `resources` | リソース使用量の値（読めなければ `null`） |

- 10-5 の結果への対応: `pass` は合格、`fail` は不合格、`unmeasured` と `error` は未計測
- 結果が `pass` でなければ step を失敗にする（出力は残る）

#### system-test.yml からの呼び方

```yaml
jobs:
  check:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      ref: ${{ steps.k6.outputs.ref }}
    steps:
      - uses: actions/checkout@<40 桁> # v7.0.1
        with:
          persist-credentials: false
      # 環境の名前と IaC の静的検査（terraform-check の expect-environment）の後に
      - id: k6
        uses: k3-ccsdd-ecosystem/actions/k6-run@<40 桁>
        with:
          mode: check
          test: ${{ inputs.test }}
          scenario: ${{ inputs.test == 'load' && inputs.scenario || '' }}
  # read-outputs: plan 用のロールで terraform-output（names: fe_url be_url）。出力 values
  # approve: needs [check, read-outputs]、environment を参照するだけ
  run:
    needs: [check, read-outputs, approve]
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      start-ms: ${{ steps.k6.outputs.start-ms }}
      end-ms: ${{ steps.k6.outputs.end-ms }}
      requests: ${{ steps.k6.outputs.requests }}
      nrql-query: ${{ steps.k6.outputs.nrql-query }}
      nrql-count-query: ${{ steps.k6.outputs.nrql-count-query }}
      nrql-condition: ${{ steps.k6.outputs.nrql-condition }}
      nrql-resources: ${{ steps.k6.outputs.nrql-resources }}
    steps:
      - uses: actions/checkout@<40 桁> # v7.0.1
        with:
          persist-credentials: false
      - id: k6
        uses: k3-ccsdd-ecosystem/actions/k6-run@<40 桁>
        with:
          mode: run
          test: ${{ inputs.test }}
          scenario: ${{ inputs.test == 'load' && inputs.scenario || '' }}
          ref: ${{ needs.check.outputs.ref }}
          fe-url: ${{ fromJSON(needs.read-outputs.outputs.values).fe_url }}
          be-url: ${{ fromJSON(needs.read-outputs.outputs.values).be_url }}
  sli:
    needs: run
    if: ${{ !cancelled() && inputs.test == 'load' && needs.run.outputs.end-ms != '' }}
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write
    steps:
      # AWS の認証（plan 用のロール）の後に
      - uses: k3-ccsdd-ecosystem/actions/ssm-parameter-env@<40 桁>
        with:
          parameter-name: <User キーのパラメータの名前>
          env-name: NEW_RELIC_API_KEY
      - uses: k3-ccsdd-ecosystem/actions/newrelic-nrql@<40 桁>
        env:
          NEW_RELIC_ACCOUNT_ID: ${{ secrets.NEW_RELIC_ACCOUNT_ID }}
        with:
          region: ${{ vars.NEW_RELIC_REGION }}
          query: ${{ needs.run.outputs.nrql-query }}
          count-query: ${{ needs.run.outputs.nrql-count-query }}
          condition: ${{ needs.run.outputs.nrql-condition }}
          start-ms: ${{ needs.run.outputs.start-ms }}
          end-ms: ${{ needs.run.outputs.end-ms }}
          requests: ${{ needs.run.outputs.requests }}
          resources: ${{ needs.run.outputs.nrql-resources }}
```

- `check` と `run` は、environment、`id-token: write`、AWS の認証、secret を持たない（「認証情報と第三者のコード」）
- `sli` の `if` の `!cancelled()` は、k6 のしきい値の不合格で `run` が失敗しても SLI を測るため。`end-ms` が空（k6 を実行する前に止まった）なら動かさない
- 件数の NRQL は、k6 がタグ `tst` を付けて送った要求（`requests`）をすべて数える条件にする。条件が狭いと件数が届かず「未計測」になる

#### 実装で確かめたこと（k6 v2.4.0、setup-k6-action v1.3.0）

- 機械で読める要約: `k6 run --summary-export <ファイル>` の要約（v2.4.0 でも既定は従来の形）を読む。タグで絞ったしきい値は `metrics["checks{tst:<ID>}"].thresholds["rate==1"]` にあり、値が `true` なら不合格（`!ok`）。v1.5.0 からの新しい形式（`--new-machine-readable-summary`）はしきい値の結果を持たないため使わない。根拠: k6 v2.4.0 の `internal/js/summary-wrapper.js`（`oldJSONSummary`）と `internal/lib/summary/machine_readable.go`、自己試験（不合格の見本の `failedThresholds`）
- `k6 inspect --execution-requirements` の出力: 省略形から作った `scenarios` と `thresholds` を含む options の JSON に、`totalDuration`（Go の時間の文字列。例 `5s`、`1m20s`）と `maxVUs` を足したもの。しきい値の式は、`abortOnFail` が無ければ文字列、あれば `{"threshold", "abortOnFail", "delayAbortEval"}`。根拠: k6 v2.4.0 の `internal/cmd/inspect.go` と `metrics/thresholds.go`
- `totalDuration` は `gracefulStop` を含む。根拠: 自己試験（duration `2s`・gracefulStop `3s` で `5s`、duration `50s` と既定の gracefulStop `30s` で時間の上限 1 分を超える）
- `setup-k6-action` は取得した k6 を検証しない（v1.3.0 の `src/k6.ts` は GitHub のリリースの tar.gz を取得して展開するだけで、チェックサムも署名も確かめない。k6 のリリースは immutable でない）。そのため `k6-run` が、バイナリの SHA-256 を `k6-sha256` と比べる。`k6-sha256` の既定は、リリースの `k6-v2.4.0-checksums.txt` と GitHub の digest で tar.gz を確かめた後に、中の `k6` から取った値
- ブラウザ（ubuntu-26.04 の runner。自己試験の実行 [52917773370](https://github.com/k3-ccsdd-ecosystem/actions/actions/runs/52917773370)）
  - k6 はブラウザを `headless_shell`、`chromium`、`chromium-browser`、`google-chrome`、… の順に PATH から探し、`K6_BROWSER_EXECUTABLE_PATH` があればそれを使う。根拠: k6 v2.4.0 の `internal/js/modules/k6/browser/chromium/browser_type.go`
  - k6 は `K6_BROWSER_*` を、k6 のプロセスの環境変数から読む（`--include-system-env-vars=false` は `__ENV` にだけ効く）。`k6-run` は `env -i` で動かすため、渡す値を `run_k6` に書く。根拠: k6 v2.4.0 の `cmd/state/state.go`、`internal/cmd/test_load.go`
  - runner の `/usr/bin/chromium` は Chromium の snapshot（`/usr/local/share/chromium/chrome-linux/chrome`）で、`--headless` の起動が `No usable sandbox!` で終わる（終了コード 134）。`kernel.apparmor_restrict_unprivileged_userns` が `1` で、カーネルのログに `profile="unprivileged_userns"` の `DENIED` が出る。`/opt/google/chrome/chrome` は、`/etc/apparmor.d/chrome` があり、サンドボックスを保ったまま起動する（終了コード 0）
  - k6 は、ブラウザが起動の途中で終わると、stderr の `:ERROR:` を含む最初の行だけを返す（`FATAL` の行を返さない）。根拠: k6 v2.4.0 の `internal/js/modules/k6/browser/common/browser_process.go`
  - ブラウザの要求は `http_reqs` に入らず、タグ `tst` も付かない。見本（3 反復）の `--out json` の点は、`browser_http_req_duration` と `browser_http_req_failed` が 9 件ずつ（`tst` なし）、`http_reqs` が 3 件（目印の要求。`tst` あり）
  - `grafana/setup-k6-action` の入力 `browser: true` は、`K6_BROWSER_ARGS=no-sandbox` を job の環境変数に出す（v1.3.0 の `src/index.ts`）。`k6-run` は `browser` を渡さない
- 拡張の自動取得: k6 v2 は `k6/x/` の import で拡張入りのバイナリを取得しうる（auto extension resolution。既定で有効）。`k6-run` は `k6/x/` の import を違反にし、`K6_AUTO_EXTENSION_RESOLUTION=false` で動かす。根拠: k6 v2.0.0 の release notes、`cmd/state/state.go`
- NerdGraph の `results` の形: `count(*)` が `[{"count": <数>}]` になることは公式ドキュメント（[NerdGraph NRQL tutorial](https://docs.newrelic.com/docs/apis/nerdgraph/examples/nerdgraph-nrql-tutorial/)）の例で確かめた。GraphQL の変数の型 `Nrql!` は公式ドキュメントに例が無く、New Relic のリポジトリ（`newrelic/logging-integrations-test-lib` の `src/nrdb.js`）の使い方で確かめた
- 未確認: `percentile` などほかの関数の `results` の形（自己試験の見本は想定の形）と、New Relic の実際の応答。自己試験は保存した見本だけを使い、New Relic には要求を送っていない。形が違えば、`sli` の job が `error`（結果が 1 つの数値でない）で止まる

### 段階 11 の脆弱性スキャンの部品

`trivy-scan` の取り決め（検査の対象、失敗のモード、除外、結果の行）と、template-infra の `ci.yml` の job `security-scan` からの呼び方を示す。設計は core の段階 11 の決定（`docs/explanation/decisions-local.md` の L358、L370）にある。

#### `trivy-scan` の検査の対象

| 対象 | 読むもの | 無いとき |
|---|---|---|
| `iac` | `envs/`、`modules/`、`observability/`、`controls/` のうち `*.tf` を持つもの（設定の検査。Trivy の `--scanners misconfig --misconfig-scanners terraform`） | 検査しない（`skipped` に出す） |
| `fe`、`be` | 入力記録 `inputs-record` の「固定する参照先」の表の `fe-input-id`・`be-input-id` の行のリポジトリとコミットの `lock-file`（既知の脆弱性の検査。`--scanners vuln`） | 入力記録が無ければ検査しない（`skipped` に出す。雛形そのもの） |

- 4 つのディレクトリを作業用のディレクトリに相対の位置を保って写し、`trivy fs` を 1 回だけ動かす。`envs/<環境>/` から `../../modules/<モジュール>` などで呼ぶローカルのモジュールは、呼び出し側の値で評価される（「実装で確かめたこと」）。結果の `location` と除外の `paths` は、リポジトリのルートからのパス（例 `modules/network/main.tf`）
- 入力記録の表は `k6-run` と同じ読み方（見出しの番号の接頭辞を無視し、列の名前で読み、セル全体がインラインコードなら中身を読む）。行は、列「入力」が `<ID> ` で始まる最初の行。`be-input-id` の既定 `5-7` は、`build-node` が be をビルドする行と同じ（7-2 の決まりで 5-1 と同じコミット）
- fe と be は、`<git-base-url>/<リポジトリ>.git` から固定先のコミットだけを `git fetch --depth=1` で取り出し、`lock-file` だけを読む。git の設定を読まず（`GIT_CONFIG_GLOBAL=/dev/null`、`GIT_CONFIG_NOSYSTEM=1`、`credential.helper` を空）、認証情報を使わない。依存を入れない。公開のリポジトリでなければ取り出せずに失敗する
- 入力記録はあるが行が読めない、取り出せない、`lock-file` が無いときは、失敗のモードによらず step を失敗にする（設定の誤りのため）
- Trivy は、`GITHUB_TOKEN` などの環境変数を渡さず（`env -i`）、`--skip-version-check --disable-telemetry` で動かす。脆弱性の DB と検査の規則の束は `$RUNNER_TEMP/trivy-scan-cache` に置き、同じ job の 2 回目からは取得し直さない。取得の失敗（レート制限など）に備えて、Trivy を 3 回まで試す
- 部品が使う runner のコマンドは、Trivy のほかに curl、git、jq、yq（mikefarah/yq。除外のファイルを JSON にして読むため。ubuntu-latest にあることを自己試験で確かめた）

#### 失敗のモード

| `fail-on-findings` | 失敗にするとき | 結果の行の `enforceBy` |
|---|---|---|
| `auto`（既定） | `root` に `gates/gate-11.md` があり、問題があるとき | あれば `gate-11`、無ければ `null` |
| `true` | 問題があるとき | `input` |
| `false` | 失敗にしない | `input` |

- 問題: 除外に無い指摘、期限切れの除外、形の違う除外のどれか
- 失敗にしないときも、指摘は結果の行と警告（`::warning::`）と Summary に出る。失敗にするのは部品の最後の step で、出力（`result-line` など）は残る

#### 除外（`.trivyignore.yaml`）の形

```yaml
misconfigurations:
  - id: AWS-0107
    statement: THR-3 受容（判断と決めた人）
    expired_at: 2027-06-30
vulnerabilities:
  - id: CVE-2021-23337
    statement: THR-5 見送り（判断と決めた人）
    expired_at: 2027-06-30
```

- Trivy の `.trivyignore.yaml` の形（[Filtering](https://trivy.dev/latest/docs/configuration/filtering/)。実験的な機能）のうち、`misconfigurations` と `vulnerabilities` だけを使う。部品が確かめるのは、`id` があること、`statement` が `THR-<n>` で始まること、`expired_at` が `yyyy-mm-dd` であること（Trivy の例のとおり引用符なしで書く。引用符付きの日付を Trivy が読むかは未確認）。ほかの種類（`secrets` など）は形の違う除外とする
- `paths`（リポジトリのルートからのパス。lock ファイルは `fe/package-lock.json`・`be/package-lock.json`）と `purls` も Trivy の決まりどおりに使える
- 期限切れ: `expired_at` が今日（UTC）以前。Trivy はその日の 0 時（UTC）を過ぎた除外を使わないため、指摘が戻り、加えて部品が `expiredIgnores` に出す。指摘が無くなっていても、期限切れの除外があれば失敗のモードで失敗する（見直しを促すため）

#### `trivy-scan` の結果の行

部品は、ログに接頭辞 `ccsdd-result ` の 1 行の JSON を出し、同じ JSON を出力 `result-line` に入れる。

```text
ccsdd-result {"part":"trivy-scan","result":"fail","failed":true,"enforce":true,"enforceBy":"gate-11","trivyVersion":"0.77.0","severity":["HIGH","CRITICAL"],"includeDevDeps":false,"total":2,"ignored":1,"expiredIgnores":[{"id":"CVE-2021-44906","statement":"THR-4 受容（決めた人）","expiredAt":"2026-12-01"}],"invalidIgnores":[],"targets":[{"target":"iac","dirs":["envs","modules","controls"],"findings":[{"id":"AWS-0107","severity":"HIGH","location":"modules/network/main.tf:17","title":"<Trivy の題>"}]},{"target":"fe","input":"6-3","repository":"<owner>/<fe>","commit":"<40 桁>","findings":[]},{"target":"be","input":"5-7","repository":"<owner>/<be>","commit":"<40 桁>","findings":[{"id":"CVE-2021-44906","severity":"CRITICAL","location":"minimist@1.2.5","title":"<Trivy の題>","fixed":"1.2.6, 0.2.4"}]}],"skipped":[]}
```

| 項目 | 内容 |
|---|---|
| `result` | `pass`（問題なし）、`findings`（問題があるが失敗にしない）、`fail`（問題があり失敗にした） |
| `failed` | 失敗にしたか |
| `enforce`、`enforceBy` | 失敗のモード（「失敗のモード」の表） |
| `severity`、`includeDevDeps` | 指摘にした重大度、開発の依存を含めたか |
| `total` | 除外に無い指摘の数（`targets[].findings` の数の和） |
| `ignored` | 除外で消えた指摘の数（Trivy の `--show-suppressed` の `ExperimentalModifiedFindings` のうち `Status` が `ignored` のもの） |
| `expiredIgnores` | 期限切れの除外（`id`、`statement`、`expiredAt`） |
| `invalidIgnores` | 形の違う除外（`id`、`reason`） |
| `targets` | 対象ごとの指摘。`iac` は `dirs`、`fe`・`be` は `input`・`repository`・`commit` を持つ |
| `targets[].findings[]` | `id`（Trivy の ID。設定は `AWS-<番号>` の形、脆弱性は `CVE-…` か `GHSA-…`）、`severity`、`location`（設定はファイルと行、脆弱性は `<パッケージ>@<版>`）、`title`、`fixed`（脆弱性だけ。直った版で、Trivy の `FixedVersion` のまま（複数はカンマ区切り）。無ければ `null`） |
| `skipped` | 検査しなかった対象と理由（`target` は `iac` か `lock`） |

- core の 11-1 の skill は、この行を `gh run view <番号> --log --job <job の ID>` で読む

#### ci.yml からの呼び方

```yaml
jobs:
  security-scan:
    name: security-scan
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@<40 桁> # v7.0.1
        with:
          persist-credentials: false
      - uses: k3-ccsdd-ecosystem/actions/trivy-scan@<40 桁>
```

- job は environment、`id-token: write`、AWS の認証、secret を持たない（「認証情報と第三者のコード」）。部品は `github.token` も使わない
- checkout は浅くてよい（既定の `fetch-depth: 1`）。部品は作業ツリーの `gates/gate-11.md`、`.trivyignore.yaml`、入力記録、IaC を読み、fe と be は自分で取り出す
- ruleset の必須のステータスチェックにすると、判定の後の main で除外に無い指摘が出たときにマージが止まる（core の L370）

#### Trivy の版と確かめ方

- 版は `0.77.0`（2026-12-01 公開。2026-12-15 の最新のリリース）。GitHub のリリースが immutable（API の `immutable: true`）で、リリースの後に差し替えられない。2026-03 の供給網の事故（[GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23)）で悪意のあるものが公開されたのは v0.69.4（GitHub のリリースなど）と v0.69.5・v0.69.6（Docker Hub のイメージだけ）。勧告は v0.69.3 以前を安全とし、immutable なリリースを 2026-03-03 から使っている。v0.70.0 以降は事故の後のリリースで、すべて immutable。最新を選ぶのは、脆弱性の DB と検査の規則の束の形（`trivy-db:2`、`trivy-checks:2`）が新しい版に合わせて更新されるため
- 部品は 0.69.4〜0.69.6 を `trivy-version` に渡されると拒む
- `trivy-sha256` の既定は、リリースの `trivy_0.77.0_checksums.txt` の `trivy_0.77.0_Linux-64bit.tar.gz` の値で、GitHub のリリースの asset の digest（`sha256:c9504e6f…`）とも一致することを確かめた
- cosign と sigstore の束での確かめは部品に入れない。理由: (1) 版と SHA-256 を部品の既定で固定するため、実行のたびの署名の確かめは、固定した値の確かめに何も足さない（タグの書き換えとリリースの差し替えは SHA-256 の不一致で止まる）。(2) 部品で確かめるには cosign のバイナリの取得（それ自体を SHA-256 で固定する）と、sigstore の信頼の根（TUF）の取得が要り、外部への要求と固定する版が増える。署名の確かめは、版を上げるときに人が行うのが効く（「4. 版の上げ方」）。0.77.0 の署名は確かめていない（未確認）

#### 実装で確かめたこと（Trivy 0.77.0）

根拠は、特に書かなければ自己試験（`self-test-trivy-scan`）のログと結果の行。

- ローカルのモジュール: `terraform init` なしで、`envs/<環境>/` から呼ぶローカルのモジュールを、呼び出し側が渡す値で評価する。見本では、既定値の無い変数 `ingress_cidrs` を `envs/dev` から `["0.0.0.0/0"]` で渡した `modules/network` の規則が `AWS-0107` になり、`location` はモジュールのファイルと行（`modules/network/main.tf:17`）。`envs/` から呼ばれるモジュールは単独のルートとしては検査しない（ログの `Scanning root module file_path="envs/dev"`）。リモートのモジュール（registry や git）の扱いは未確認
- lock ファイル: `node_modules` なしで `package-lock.json`（lockfileVersion 3）だけを検査できる（ログに出る `Run "npm install" to collect the license information` はライセンスの情報についてで、脆弱性の検出は行われる）。開発の依存（`"dev": true`）は既定で含まない（ログの `Suppressing dependencies for development and testing`。見本の fe の開発の依存 `minimist@1.2.5` の CVE-2021-44906 は、`include-dev-deps: true` のときだけ出る）
- 脆弱性の DB は `mirror.gcr.io/aquasec/trivy-db:2` から認証なしで取得した（ログ）。取得先の既定は `mirror.gcr.io/aquasec/trivy-db:2`、だめなら `ghcr.io/aquasecurity/trivy-db:2`（`--db-repository` の既定。0.77.0 の CLI の参照）。検査の規則の束も認証なしで取得した（ログの `Downloading the checks bundle`）。取得先はログに出ず、既定は `mirror.gcr.io/aquasec/trivy-checks:2`（`--checks-bundle-repository` の既定）。同じ job の 2 回目からは、キャッシュの DB と束を使う（ログの `Using existing checks from cache`）
- レート制限: 自己試験では取得は 1 回で成功し、部品の 3 回までの試し直しは動かなかった。GitHub-hosted runner でレート制限に当たるかは未確認。部品は試し直しで備え、DB は既定で 2 つの取得先を持つ
- 除外: `--ignorefile` の `.trivyignore.yaml` は、設定の検査（`misconfigurations` の `AWS-0095`、`AWS-0107`）と脆弱性の検査（`vulnerabilities` の CVE）の両方に効く。除外で消えた指摘は、`--show-suppressed` で Result ごとの `ExperimentalModifiedFindings`（`Type`、`Status: "ignored"`、`Statement`、`Source`（除外のファイルの絶対パス）、`Finding`）に出る（設定の検査の分も出る）
- 期限切れ: `expired_at` を過ぎた指摘は除外に使われず、指摘が戻る（見本の CVE-2021-44906。`ignored` が 1 減る）。Trivy 自身は期限切れを失敗にしないため、部品が `.trivyignore.yaml` を読んで `expiredIgnores` に出し、失敗のモードで失敗にする
- JSON の出力の形: `{SchemaVersion: 2, ArtifactType: "filesystem", Results: [...]}`。Result は `Target`（作業用のディレクトリからのパス。lock は `fe/package-lock.json`、設定は指摘のあるファイルか、指摘の無いルートのモジュールのディレクトリ `envs/dev`）、`Class`（`config` か `lang-pkgs`）、`Type`（`terraform` か `npm`）と、`Misconfigurations`、`Vulnerabilities`、`MisconfSummary`、`Packages`、`ExperimentalModifiedFindings`。設定の指摘は `ID`（`AWS-0107` の形。`AVD-` の接頭辞も `AVDID` も無い）、`Title`、`Severity`、`Status`、`CauseMetadata`（`StartLine` など）ほか。脆弱性の指摘は `VulnerabilityID`、`PkgName`、`InstalledVersion`、`FixedVersion`、`Severity`、`Title` ほか
- 検査の規則の中身: 0.77.0 の `AWS-0107` は SSH と RDP の 0.0.0.0/0 からの受け付けだけを指摘し（題 `Security groups should not allow unrestricted ingress to SSH or RDP from any IP address.`、重大度 HIGH）、443 番の 0.0.0.0/0 は指摘しない（自己試験の最初の実行で、443 番の見本に指摘が出なかった）。脅威モデリング（11-1）は、Trivy の指摘が無いことを、公開の入口が安全なことの根拠にしない
- lock ファイルの見本の lodash 4.17.20 には、CVE-2021-23337 に加えて CVE-2026-4800（HIGH）が出る。DB の更新で指摘は増えうるため、自己試験の除外の見本は、そのとき出る ID をすべて書く（DB の更新で自己試験が失敗したら、ログの ID を見本の除外に足す）

## 4. 版の上げ方

1. このリポジトリでブランチを切って部品を直し、PR を作る。CI（`check-actions`）の合格を確かめてマージする
2. 部品を使う雛形で、部品の SHA を 1 のマージでできた main のコミットの SHA に置き換える PR を作り、雛形の CI の合格を確かめてマージする
3. 作った製品リポジトリへは、雛形の README の「core への追従」で届く（CI の定義は雛形から写すファイル）

- 手順の詳細と確かめ方は、core の [core の保守](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/how-to/maintain.md) の「CI の部品の更新」にある
- 部品が新しい gate-checker か配布スクリプトの動き（オプションなど）を使うときは、先に core を変えて雛形へ配ってから、2 を行う
- 外部の action は、タグを `gh api repos/<owner>/<repo>/git/ref/tags/<タグ>` で 40 桁の SHA に引いて固定し、タグを行末のコメントに書く。このリポジトリに外部の action の版を自動で更新する仕組みは無い。外部の action と、部品の既定のツールの新しい版と脆弱性の公表は、core の外の版と脆弱性の見張り（core の機能仕様書の F5-8）が、core の Issue（ラベル `検知`）で知らせる。版は、この手順で上げる
- `k6-run` の k6 の版を上げるときは、`k6-version` と `k6-sha256` の既定を一緒に変える。`k6-sha256` は、リリースの `k6-v<版>-checksums.txt` で `k6-v<版>-linux-amd64.tar.gz` を確かめてから、その中の `k6` の SHA-256 を取る。自己試験（6）の合格を確かめる
- `trivy-scan` の Trivy の版を上げるときは、`trivy-version` と `trivy-sha256` の既定と、自己試験の判定（`test/trivy-scan/assert.sh` の版）を一緒に変える
  1. Trivy の [Security Advisories](https://github.com/aquasecurity/trivy/security/advisories) とリリースの一覧を読み、事故の影響を受けた版でなく、リリースが immutable（`gh api repos/aquasecurity/trivy/releases/tags/v<版> --jq .immutable` が `true`）の版を選ぶ
  2. `trivy-sha256` は、リリースの `trivy_<版>_checksums.txt` の `trivy_<版>_Linux-64bit.tar.gz` の値。`gh api repos/aquasecurity/trivy/releases/tags/v<版> --jq '.assets[] | select(.name == "trivy_<版>_Linux-64bit.tar.gz") | .digest'` とも一致することを確かめる
  3. cosign が手元にあれば、`trivy_<版>_Linux-64bit.tar.gz.sigstore.json` で署名を確かめる（勧告の「How to Verify」の `cosign verify-blob --certificate-identity-regexp 'https://github\.com/aquasecurity/' --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' --bundle …`）
  4. 自己試験（6）の合格を確かめる。新しい版で JSON の形や ID の形が変わると、自己試験が失敗する

## 5. 未実装の部品

次の部品は、エコシステムの役割として予定しているが、まだ無い。

| 部品 | 役割 | 今の扱い |
|---|---|---|
| CI 上の AI レビュー | PR の成果物とコードを CI の中で AI がレビューする（F3-3） | レビューは製品リポジトリの Claude Code の subagent が行う |

- 外の新しい版と脆弱性の公表（skills-vendored の上流の skill の更新、エコシステムのリポジトリの依存の脆弱性を含む）を見つけて知らせることは、部品にせず、core の外の版と脆弱性の見張り（core の機能仕様書の F5-8。core の L442）が、core の Issue で知らせる
- 段階 11 の fe・be の lock ファイルの検査は、稼働中の版（infra の入力記録の固定先）だけを、infra の `security-scan` の job で `trivy-scan` が行う（3 の「段階 11 の脆弱性スキャンの部品」）。fe・be の雛形の CI には、依存の検査を足さない（理由は core の L358）

## 6. このリポジトリの CI

PR ごとと main への push ごとに、job `check-actions` が `scripts/check-actions.sh` を実行する。手元でも、リポジトリのルートで `bash scripts/check-actions.sh` を実行すると同じ検査になる（bash と jq を使う）。

| 検査 | 不合格になるとき |
|---|---|
| 部品の形 | `<部品名>/action.yml` が無い。`runs.using` が `composite` ではない。`name` が部品名と違う。`description` が無い |
| 版の固定 | 部品と `.github/workflows/` の `uses:` が、40 桁のコミット SHA で固定されていない（workflow の `./<部品名>` は除く） |
| 部品のファイル | 部品が `"$ACTION_DIR/<ファイル>"` で呼ぶファイルが無い。シェルのスクリプトが `bash -n` を通らない。jq のモジュールが読み込めない |

- 部品の動きは、原則として部品の版を上げる雛形の PR（4 の 2）で、雛形の CI が新しい部品で検査を実行して確かめる
- `k6-run`、`newrelic-nrql`、`terraform-plan`、`terraform-apply`、`trivy-scan` は、このリポジトリの自己試験でも確かめる。見本は `test/` にあり、部品として配られない。外部の宛先に要求を送らない。例外は `terraform-plan` と `terraform-apply` の Terraform のバイナリ（`hashicorp/setup-terraform`）の取得と、`trivy-scan` の、Trivy のバイナリ（GitHub のリリース）と、脆弱性の DB と検査の規則の束（OCI のレジストリ）の取得だけ

| job | 確かめること |
|---|---|
| `self-test-k6-check (<見本>)` | `k6-run` の検査のモードが、合格する見本を通し、決まりと上限に反する見本を期待するコードで止める |
| `self-test-k6-run` | `k6-run` の実行のモードを、job の中で起動した localhost の HTTP サーバに対して動かし、結果の行を読む。ブラウザのシナリオの見本（`k6/browser` で画面を開く）が、runner の Google Chrome で起動して合格する |
| `self-test-newrelic-nrql` | `newrelic-nrql` の、応答の JSON からの値の取り出しと合格の条件の比較 |
| `self-test-terraform-plan` | `terraform-plan` の、plan の JSON からの変更の行と Summary の表の行（置き換えの理由の属性の名前）と件数の取り出し（リソースの変更あり・出力だけの変更・変更なし・置き換えの理由）と、出力 `changed`・`changed-environments`。`-json` の行の見本と、Terraform を動かした出力（成功する plan と失敗する plan）から作るログの行に、見本に入れた目印の値（ID、`detail`、`snippet` の式の値、出力の値、要約の中の数字と Base64 の並び）が無いことと、終了コード。環境は `terraform_data` とローカルの state の見本で、backend も AWS の provider も使わない |
| `self-test-terraform-apply` | `terraform-apply` の、成功する apply と失敗する apply（apply の後に出力の式が失敗する）の outcome。Terraform を動かした出力から作るログの行に、目印の値（ID、出力の値、式の値）が無いことと、終了コード。環境は `terraform-plan` と同じ形の見本 |
| `self-test-trivy-scan` | `trivy-scan` の、指摘の出る見本・出ない見本・除外で消える見本・期限の切れた除外・形の違う除外・`gates/gate-11.md` の有無と `fail-on-findings` での失敗の切り替え・開発の依存・入力記録の無い見本。fe と be のリポジトリは job の中で作るローカルの bare リポジトリ（`git-base-url: file://…`） |

- 自己試験の job は ruleset の必須のステータスチェックに入れていない（7）。必須にするときは `main.json` を直して適用し直す

## 7. リポジトリの設定

main の ruleset、secret scanning と push protection、外部の貢献者の workflow の実行の承認は、リポジトリの設定でファイルからは効かない。所有者（リポジトリの管理者）が、このリポジトリのクローンのルートで 1 回だけ適用する（core の L233、L234、L268、L306）。

定義（`.github/rulesets/main.json`）を変える PR をマージした後は、下のコマンドではなく、[core の保守の「リポジトリの設定の適用」](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/how-to/maintain.md)の手順で、ruleset を適用し直す（core の L428）。

| 設定 | 内容 |
|---|---|
| ruleset `main`（`.github/rulesets/main.json`） | main の削除と force push の禁止、PR の必須（承認の件数 0）、必須のステータスチェック `check-actions`、bypass なし |
| secret scanning と push protection | 秘密情報を含む push を GitHub が拒否する。公開リポジトリでは GitHub Secret Protection なしで使える |
| 外部の貢献者の workflow の実行の承認 | リポジトリのメンバーでない人のフォークからの PR の workflow を、所有者が承認するまで動かさない（画面では Settings > Actions > General の「Require approval for all external contributors」） |

```bash
gh api -X POST repos/k3-ccsdd-ecosystem/actions/rulesets --input .github/rulesets/main.json
gh api repos/k3-ccsdd-ecosystem/actions/rulesets --jq '.[].name'   # main が出る
gh api -X PATCH repos/k3-ccsdd-ecosystem/actions -f 'security_and_analysis[secret_scanning][status]=enabled' -f 'security_and_analysis[secret_scanning_push_protection][status]=enabled' --jq '.security_and_analysis | [.secret_scanning.status, .secret_scanning_push_protection.status]'   # ["enabled","enabled"] が出る
gh api -X PUT repos/k3-ccsdd-ecosystem/actions/actions/permissions/fork-pr-contributor-approval -f approval_policy=all_external_contributors
gh api repos/k3-ccsdd-ecosystem/actions/actions/permissions/fork-pr-contributor-approval --jq .approval_policy   # all_external_contributors が出る
```

- 適用の後は、main への変更は「版の上げ方」の 1 のとおり、ブランチと PR で行う（main への直接の push は拒否される）
- job `check-actions` の名前を変えるときは、`main.json` も直して適用し直す。直さないと、どの PR もマージできなくなる

## 8. ライセンス

MIT（[LICENSE](./LICENSE)）。core と雛形と同じ。

- `k6-run` が使う k6 は AGPL-3.0（[grafana/k6](https://github.com/grafana/k6)）。このリポジトリは k6 を同梱も改変もせず、runner が実行のたびに `grafana/setup-k6-action`（Apache-2.0）で GitHub のリリースから取得して使うだけ
- `trivy-scan` が使う Trivy は Apache-2.0（[aquasecurity/trivy](https://github.com/aquasecurity/trivy)）。このリポジトリは Trivy を同梱も改変もせず、runner が実行のたびに GitHub のリリースから取得して使うだけ
