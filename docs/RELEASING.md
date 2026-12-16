# Sutto リリース・署名・自動更新セットアップ手順

Sutto は **Apple Developer ID 署名＋公証（Notarization）** と **Sparkle 2（EdDSA 署名＋署名済み `appcast.xml`＋Bundle ID 検証）** を使い、GitHub Actions（`.github/workflows/release.yml`）からタグ push で自動リリースできます。

秘密鍵や証明書はリポジトリに一切コミットせず、すべて GitHub の `release` Environment Secrets でのみ管理します。

---

## 1. 初回セットアップ（1 回だけ）

### 1-1. Sparkle EdDSA 鍵ペアの生成

Sparkle `2.11.0` の `generate_keys` で Ed25519 鍵ペアを生成します。秘密鍵は一時ディレクトリ内に `umask 077` で書き出し、パスワードマネージャや GitHub Secret へ登録したあとに破棄します（ローカル Keychain にもバックアップが残るため、万一 CI 鍵を失効させないよう安全に保管してください）。

```sh
(
  set -euo pipefail
  umask 077
  TMP_SPARKLE="$(mktemp -d)"
  trap 'rm -rf "$TMP_SPARKLE"' EXIT

  curl -fsSL https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o "$TMP_SPARKLE/sparkle.tar.xz"
  echo "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  $TMP_SPARKLE/sparkle.tar.xz" | shasum -a 256 -c -
  tar -xJf "$TMP_SPARKLE/sparkle.tar.xz" -C "$TMP_SPARKLE" ./bin/generate_keys

  # 1) 鍵ペアを生成し、表示された SUPublicEDKey（公開鍵）を控える
  "$TMP_SPARKLE/bin/generate_keys"

  # 2) GitHub CLI で release 環境の Secret へ直接登録（クリップボード履歴を経由しない）
  "$TMP_SPARKLE/bin/generate_keys" -x "$TMP_SPARKLE/private.key"
  gh secret set SPARKLE_EDDSA_PRIVATE_KEY --env release < "$TMP_SPARKLE/private.key"
)
```

- 表示された **公開鍵**（Base64 32 バイト）を `gh secret set SPARKLE_EDDSA_PUBLIC_KEY --env release` で登録します。
- `SUSignedFeedFailureExpirationInterval` を `0` に固定しているため、秘密鍵を紛失すると既存クライアントへの自動更新ができなくなります（その場合は新しい鍵で手動再インストールが必要）。秘密鍵のバックアップをパスワードマネージャ等に必ず保管してください。

### 1-2. Developer ID Application 証明書（`.p12`）のエクスポート

1. キーチェーンアクセスで **Developer ID Application: ...** 証明書と秘密鍵を選択して `.p12` 形式で書き出し、強力なパスワードを付けます。
2. クリップボードを経由せず GitHub Secret へ直接登録し、登録確認後に一時 `.p12` を削除します。

```sh
base64 -i DeveloperIDApplication.p12 | tr -d '\n' | gh secret set APPLE_DEVELOPER_CERT_P12 --env release
# 登録確認後、不要なエクスポートファイルを削除
rm -f DeveloperIDApplication.p12
```

### 1-3. App Store Connect Team API Key（公証用）の作成

`notarytool` に `--issuer` を渡すため、**Team API Key** を作成します（個人用 API Key は不可）。

1. [App Store Connect > ユーザーとアクセス > 統合 > App Store Connect API > チームキー](https://appstoreconnect.apple.com/access/integrations/api) で新しいキーを作成（ロール: `Developer` 以上）。
2. `Issuer ID`、`Key ID`、`AuthKey_XXXXXXXXXX.p8` を控えます。
3. Secret へ登録し、`.p8` は安全なバックアップ先へ移動します。

```sh
base64 -i AuthKey_XXXXXXXXXX.p8 | tr -d '\n' | gh secret set APPLE_NOTARY_KEY_BASE64 --env release
```

### 1-4. GitHub Repository の `release` Environment と保護ルール設定

GitHub リポジトリの **Settings > Environments > New environment** で `release` を作成し、以下を必ず設定してください。

- **Deployment branches and tags**: `Selected branches and tags` → タグ規則 `v*` のみ許可
- **Required reviewers**: 自分を追加（タグ push 後の本番署名・公開前に承認を挟む）
- **Repository Rulesets（推奨）**: `v*` タグの作成者を管理者のみに制限し、既存タグの上書き・削除を禁止

`release` Environment に登録する Secrets:

| Secret 名 | 内容 |
| --- | --- |
| `APPLE_DEVELOPER_CERT_P12` | Base64 化した Developer ID Application `.p12` |
| `APPLE_DEVELOPER_CERT_PASSWORD` | `.p12` エクスポート時のパスワード |
| `APPLE_NOTARY_KEY_BASE64` | Base64 化した App Store Connect Team API `.p8` |
| `APPLE_NOTARY_KEY_ID` | App Store Connect API Key ID |
| `APPLE_NOTARY_ISSUER_ID` | App Store Connect Team Issuer ID（UUID） |
| `SPARKLE_EDDSA_PRIVATE_KEY` | Sparkle Ed25519 秘密鍵 |
| `SPARKLE_EDDSA_PUBLIC_KEY` | Sparkle Ed25519 公開鍵（Base64 32 バイト） |
| `HOMEBREW_TAP_DEPLOY_KEY`（任意・推奨） | `satoooh/homebrew-tap` のみに書き込み権限を持つ専用 SSH Deploy Key（秘密鍵） |
| `HOMEBREW_TAP_TOKEN`（任意・代替） | `satoooh/homebrew-tap` のみに Contents Read/Write 権限を持つ Fine-grained PAT |

*(PR で動く `.github/workflows/ci.yml` は `contents: read` のみで `release` Environment を参照しないため、PR ビルドから Secrets にアクセスされることはありません。)*

---

## 2. リリース手順

`main` に変更をマージしたあと、厳格な `vX.Y.Z` 形式でタグを打って push します。

```sh
git tag -a v1.4.0 origin/main -m "Sutto v1.4.0"
git push origin v1.4.0
```

GitHub Actions が 2 段階ジョブで実行されます。

1. **`preflight`（読み取り専用・Secrets なし）**: タグが `vX.Y.Z` 形式かつ `origin/main` の祖先であることを検証し、`swift test` を実行
2. **`release`（`release` Environment・承認後に実行）**:
   - 一時キーチェーンへ Developer ID 証明書をインポート（`-T /usr/bin/codesign -T /usr/bin/security`、`.p12` は直後に削除）
   - `Sutto.app` と `Sparkle.framework` 内包バイナリ（XPC / Autoupdate / Updater.app）を内側から Hardened Runtime 署名
   - Apple Notarization へ提出（JSON で `status == Accepted` を検証）→ ステープル → `spctl --assess` 検証
   - Sparkle `2.11.0` の `sign_update`（SHA-256 検証済み）で zip と `appcast.xml` に EdDSA 署名を付与し、`Sutto.app` 内の実際の `SUPublicEDKey` で zip 署名を CryptoKit 検証
   - GitHub Release を `--verify-tag` で新規作成し、`Sutto-<ver>-arm64.zip`、`Sutto-<ver>-arm64.zip.sha256`、`appcast.xml` を公開（既存リリースへの上書きは拒否）
   - `HOMEBREW_TAP_DEPLOY_KEY`（推奨・専用 SSH Deploy Key）または `HOMEBREW_TAP_TOKEN` が設定されていれば、`satoooh/homebrew-tap` の `Casks/sutto.rb` を自動更新
   - 最終ステップ（`if: always()`）で固定パスの一時キーチェーン・秘密鍵ファイル・一時ディレクトリを破棄し、残存がないことを検証

---

## 3. ユーザーのインストールと自動更新

- **GitHub Releases**: ダウンロードして解凍・起動すると、Apple 公証済みのため Gatekeeper で正規配布物として検証されます。起動後は Sparkle 2 が `https://github.com/satoooh/sutto/releases/latest/download/appcast.xml`（EdDSA 署名＋Bundle ID 検証必須）を定期確認し、既定でバックグラウンドダウンロードと次回終了時の自動更新を行います。
- **Homebrew（Tap 作成後）**:
  ```sh
  brew install --cask satoooh/tap/sutto
  ```
- **完全オフライン / 手動更新のみにしたい場合**: **Sutto > 設定… (`⌘,`)** から「アップデートを自動的に確認」「アップデートを自動的にダウンロードしてインストール」、および「リモートの HTTPS 画像・動画を表示」をオフにします。
