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
| `k6-run` | 段階 10 の試験のスクリプトの決まりと負荷の上限（検査のモード）、k6 での試験の実行と結果の行（実行のモード） | `check`、`run` | F9-10 | infra |
| `newrelic-nrql` | 負荷試験の SLI の実測（NRQL を NerdGraph で実行し、合格の条件と比べる） | `sli` | F9-10 | infra |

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

- 認証情報のある job（`id-token: write`、AWS の認証、secret、environment のどれかを持つ job）で動く部品は、製品のコードとその依存（npm パッケージの install スクリプトを含む）を実行しない。実行するのは、40 桁の SHA で固定した action、Terraform（provider は `.terraform.lock.hcl` の hash で固定）、AWS CLI、curl、jq だけ
- 製品の fe と be のビルド（`npm ci`、`npm run build`）は `build-node` だけが行い、`build-node` を呼ぶ job は `permissions: contents: read` だけにして、environment、`id-token: write`、AWS の認証、secret を持たせない。配布物は artifact でデプロイの job へ渡す
- 段階 10 の試験のスクリプト（製品の k6 の JavaScript）は `k6-run` だけが動かす（`k6 inspect` も初期化のコードを実行する）。`k6-run` を呼ぶ job（`check`、`run`）は `build-node` と同じく `permissions: contents: read` だけにする。`newrelic-nrql` は curl と jq だけを使い、製品のスクリプトを動かさない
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
| `k6-run` | `mode`（必須。`check` か `run`）、`test`（必須。`integration` か `load`）、`scenario`（空。`load` の `TST` の ID）、`root`、`directory`（`docs/10-system-test`）、`stage-branch`（`stage-10`）、`ref`（空）、`fe-url`・`be-url`（空。`run` では必須）、`run-id`（`<run_id>-<run_attempt>`）、`fe-input-id`（`6-4`）、`be-input-id`（`4-5`）、`k6-version`（`2.4.0`）、`k6-sha256`（その版の値） | `ref`、`violations`、`max-vus`、`total-seconds`、`scenarios`、`nrql-query`、`nrql-count-query`、`nrql-condition`、`nrql-resources`、`result`、`result-line`、`exit-code`、`start-ms`、`end-ms`、`requests`、`fe-commit`、`be-commit` | `contents: read` だけ | しない（決まり） |
| `newrelic-nrql` | `region`（必須。`US` か `EU`）、`query`・`count-query`・`condition`・`start-ms`・`end-ms`・`requests`（必須）、`resources`（`[]`）、`delay-seconds`（`180`）、`attempts`（`10`）、`interval-seconds`（`60`） | `result`、`value`、`count`、`result-line` | `contents: read`、`id-token: write` | plan 用のロール（`ssm-parameter-env` で User キーを読むため） |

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

### 段階 10 の試験の部品

`k6-run` と `newrelic-nrql` の取り決め（モード、読む文書、結果の行）と、template-infra の `system-test.yml` からの呼び方を示す。設計は core の段階 10 の決定（`docs/explanation/decisions-local.md` の L346〜L349）にある。

#### `k6-run` のモードと読むファイル

| モード | 呼ぶ job | 行うこと | 失敗するとき |
|---|---|---|---|
| `check` | `check`（承認の前） | 検査だけ | 検査の違反 |
| `run` | `run`（承認の後） | 同じ検査の後に k6 で試験を実行し、結果の行を出す | 検査の違反、結果が `pass` でない |

- 試験のファイルは、`ref` を渡せばそのコミット、空ならリモートの `stage-branch` の先端、無ければ取り出したコミットの `directory` から読む。`run` の job には `check` の job の出力 `ref` を渡し、承認の前に検査したファイルで試験する
- 読むファイル: `test: integration` は `integration.js`、`test: load` は `load/<scenario>.js` と `load.md`、`run` では加えて `inputs.md`（10-1 の入力記録）
- `run` の検査は、試験と同じ `fe-url`・`be-url`・`run-id` を渡して行う（スクリプトが環境変数で options を変えても、実行する options を検査する）
- `run` で結果が `pass` でなくても、出力（`start-ms`、`end-ms`、`requests` など）は残る。負荷試験の合否は SLI の実測で決めるため、`sli` の job は `run` の失敗でも動かす（「system-test.yml からの呼び方」）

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
- `scenarios[]` の計測値: タグ `tst` が `<ID>` の要求の `http_reqs`（`requests`）、`http_req_failed` の割合（`failedRate`）、`http_req_duration` の 95 パーセンタイルと最大（ミリ秒。k6 の Trend と同じ線形補間）。`failedChecks` は、タグ `tst` が `<ID>` の check のうち不合格のものの名前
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
- 拡張の自動取得: k6 v2 は `k6/x/` の import で拡張入りのバイナリを取得しうる（auto extension resolution。既定で有効）。`k6-run` は `k6/x/` の import を違反にし、`K6_AUTO_EXTENSION_RESOLUTION=false` で動かす。根拠: k6 v2.0.0 の release notes、`cmd/state/state.go`
- NerdGraph の `results` の形: `count(*)` が `[{"count": <数>}]` になることは公式ドキュメント（[NerdGraph NRQL tutorial](https://docs.newrelic.com/docs/apis/nerdgraph/examples/nerdgraph-nrql-tutorial/)）の例で確かめた。GraphQL の変数の型 `Nrql!` は公式ドキュメントに例が無く、New Relic のリポジトリ（`newrelic/logging-integrations-test-lib` の `src/nrdb.js`）の使い方で確かめた
- 未確認: `percentile` などほかの関数の `results` の形（自己試験の見本は想定の形）と、New Relic の実際の応答。自己試験は保存した見本だけを使い、New Relic には要求を送っていない。形が違えば、`sli` の job が `error`（結果が 1 つの数値でない）で止まる

## 4. 版の上げ方

1. このリポジトリでブランチを切って部品を直し、PR を作る。CI（`check-actions`）の合格を確かめてマージする
2. 部品を使う雛形で、部品の SHA を 1 のマージでできた main のコミットの SHA に置き換える PR を作り、雛形の CI の合格を確かめてマージする
3. 作った製品リポジトリへは、雛形の README の「core への追従」で届く（CI の定義は雛形から写すファイル）

- 手順の詳細と確かめ方は、core の [core の保守](https://github.com/k3-ccsdd-ecosystem/core/blob/main/docs/how-to/maintain.md) の「CI の部品の更新」にある
- 部品が新しい gate-checker か配布スクリプトの動き（オプションなど）を使うときは、先に core を変えて雛形へ配ってから、2 を行う
- 外部の action は、タグを `gh api repos/<owner>/<repo>/git/ref/tags/<タグ>` で 40 桁の SHA に引いて固定し、タグを行末のコメントに書く。このリポジトリに外部の action の版を自動で更新する仕組みは無い
- `k6-run` の k6 の版を上げるときは、`k6-version` と `k6-sha256` の既定を一緒に変える。`k6-sha256` は、リリースの `k6-v<版>-checksums.txt` で `k6-v<版>-linux-amd64.tar.gz` を確かめてから、その中の `k6` の SHA-256 を取る。自己試験（6）の合格を確かめる

## 5. 未実装の部品

次の部品は、エコシステムの役割として予定しているが、まだ無い。

| 部品 | 役割 | 今の扱い |
|---|---|---|
| CI 上の AI レビュー | PR の成果物とコードを CI の中で AI がレビューする（F3-3） | レビューは製品リポジトリの Claude Code の subagent が行う |
| 更新 bot | skills-vendored の上流の skill の更新を見つけて PR にする | 人が skills-vendored で更新を確かめる（F5-5） |
| 依存監査 | 依存ライブラリの既知の脆弱性を検査する | 部品は無い |

## 6. このリポジトリの CI

PR ごとと main への push ごとに、job `check-actions` が `scripts/check-actions.sh` を実行する。手元でも、リポジトリのルートで `bash scripts/check-actions.sh` を実行すると同じ検査になる（bash と jq を使う）。

| 検査 | 不合格になるとき |
|---|---|
| 部品の形 | `<部品名>/action.yml` が無い。`runs.using` が `composite` ではない。`name` が部品名と違う。`description` が無い |
| 版の固定 | 部品と `.github/workflows/` の `uses:` が、40 桁のコミット SHA で固定されていない（workflow の `./<部品名>` は除く） |
| 部品のファイル | 部品が `"$ACTION_DIR/<ファイル>"` で呼ぶファイルが無い。シェルのスクリプトが `bash -n` を通らない。jq のモジュールが読み込めない |

- 部品の動きは、原則として部品の版を上げる雛形の PR（4 の 2）で、雛形の CI が新しい部品で検査を実行して確かめる
- `k6-run` と `newrelic-nrql` は、このリポジトリの自己試験でも確かめる。見本は `test/` にあり、部品として配られない。外部の宛先に要求を送らない

| job | 確かめること |
|---|---|
| `self-test-k6-check (<見本>)` | `k6-run` の検査のモードが、合格する見本を通し、決まりと上限に反する見本を期待するコードで止める |
| `self-test-k6-run` | `k6-run` の実行のモードを、job の中で起動した localhost の HTTP サーバに対して動かし、結果の行を読む |
| `self-test-newrelic-nrql` | `newrelic-nrql` の、応答の JSON からの値の取り出しと合格の条件の比較 |

- 自己試験の job は ruleset の必須のステータスチェックに入れていない（7）。必須にするときは `main.json` を直して適用し直す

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

- `k6-run` が使う k6 は AGPL-3.0（[grafana/k6](https://github.com/grafana/k6)）。このリポジトリは k6 を同梱も改変もせず、runner が実行のたびに `grafana/setup-k6-action`（Apache-2.0）で GitHub のリリースから取得して使うだけ
