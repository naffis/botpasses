# KEK wrap and rotation

Platform KEK wrap: [ADR 0007](../adr/0007-kms-wrapped-kek.md).

Laptop commands. Fly OIDC (`AWS_ROLE_ARN`) exists only on the Machine. `vault kek-wrap` and `vault kek-rotate` use AWS SSO or a short-lived console Encrypt. Do not put AWS access keys in git or Fly secrets.

EncryptionContext (must match on Encrypt and Decrypt):

```
purpose=vault-kek
plane=staging|production
app=botpasses-staging|botpasses-prod   # FLY_APP_NAME
```

IAM: trust `oidc.fly.io/<org-slug>`, audience `sts.amazonaws.com`, `sub` `<org-slug>:botpasses-staging:*` / `<org-slug>:botpasses-prod:*`. Allow `kms:Decrypt` only when `kms:EncryptionContext:purpose` is `vault-kek` and `kms:EncryptionContext:app` is that Fly app.

`<org-slug>` is the last path segment of the `iss` URL in the Machine's token, not the slug `fly orgs list` prints (a personal org lists as `personal` but issues tokens as its real slug). Read it on the Machine: `fly ssh console -C 'sh -c "cut -d. -f2 $AWS_WEB_IDENTITY_TOKEN_FILE"'` and base64-decode the claims. It is kept in `.env.ops` as `FLY_ORG_SLUG`. A wrong issuer fails with `InvalidIdentityTokenException`.

## Status

Both planes cut over 2026-12-03: one CMK per plane (aliases `alias/botpasses-staging-kek`, `alias/botpasses-prod-kek`), roles `botpasses-staging-kms` and `botpasses-prod-kms`, `VAULT_KEK_REQUIRE_KMS=1`, raw `VAULT_KEK` unset. The wrapped blobs and ARNs are also in the main checkout's gitignored `.env.local`; an AWS admin can decrypt them with the encryption context below if the raw key is ever needed (rollback, restore).

## First cutover (staging)

1. Create a CMK in AWS. Note the key id / ARN.
2. Create the IAM OIDC provider and role. Set `AWS_ROLE_ARN` on the Fly app (`fly.toml` `[env]` or `fly secrets set`).
3. On a laptop with AWS SSO:

```bash
export VAULT_KMS_KEY_ID=arn:aws:kms:...
export AWS_REGION=<cmk region>
export VAULT_DEPLOY_PLANE=staging
export FLY_APP_NAME=botpasses-staging
printf '%s' "$VAULT_KEK" | npx vault kek-wrap
```

4. `fly secrets set AWS_ROLE_ARN=<arn> AWS_REGION=<cmk region> -a botpasses-staging`. Fly then provides `AWS_WEB_IDENTITY_TOKEN_FILE`; the KMS client needs `AWS_REGION` (Fly sets only `FLY_REGION`). The plane still boots raw. Prove the Machine can unwrap before switching: run a one-off KMS `Decrypt` of the wrapped blob over `fly ssh console` and compare it to the raw key.
5. `fly secrets set VAULT_KEK_WRAPPED=<base64> VAULT_KMS_KEY_ID=<arn> -a botpasses-staging`. Restart. Confirm `GET https://staging.botpasses.com/health` is 200.
6. `fly secrets set VAULT_KEK_REQUIRE_KMS=1 -a botpasses-staging`
7. `fly secrets unset VAULT_KEK -a botpasses-staging`

Prod is the same with `botpasses-prod` after staging is green.

## Verify names only (AC-01)

`fly secrets list` prints names, not values. Do not paste values into chat, git, or the changelog.

On `botpasses-staging` and `botpasses-prod` the name list must include `VAULT_KEK_WRAPPED`, `VAULT_KMS_KEY_ID`, `AWS_ROLE_ARN`, and `VAULT_KEK_REQUIRE_KMS`, and must not include `VAULT_KEK`. Then `GET /health` is 200.

If `VAULT_KEK` is still listed, finish the first-cutover steps above before deploying an image that claims dump-plus-Fly-secrets resistance. Code that hides inboxes and OAuth tokens from Neon still helps a dump without the KEK.

## Rollback

A plane uses KMS whenever `VAULT_KEK_WRAPPED` and `VAULT_KMS_KEY_ID` are both set, even with a raw `VAULT_KEK` present, so rollback has to remove the wrapped blob. `<raw>` is the plaintext of the current wrapped KEK.

```bash
fly secrets set --stage VAULT_KEK=<raw> -a botpasses-staging|botpasses-prod
fly secrets unset VAULT_KEK_REQUIRE_KMS VAULT_KEK_WRAPPED -a botpasses-staging|botpasses-prod
```

The second command deploys both changes together. Confirm `/health` is 200. Item rows are unchanged.

## Rotate the platform KEK

The process accepts two KEKs at once: the current one (`VAULT_KEK_WRAPPED` or raw `VAULT_KEK`) and the one being retired (`VAULT_KEK_PREVIOUS_WRAPPED`, or raw `VAULT_KEK_PREVIOUS` where raw is still allowed). Every org DEK and the identity DEK is opened with the current KEK first; a row still under the previous KEK opens with it and is re-wrapped under the current KEK in place (audit `dek_rewrapped`, log `dek_rewrapped`). Traffic therefore finishes the rotation on its own, without a maintenance window, and a process that restarts mid-way carries on. Boot refuses a previous key that equals the current one, a raw previous key under `VAULT_KEK_REQUIRE_KMS=1`, a bad key length, and both forms set at once (exit 78).

Order matters: the new KEK goes in as current with the old one as previous. Never run a process that has only the new KEK against a database that still has rows under the old one.

1. Generate the new KEK and wrap it: `openssl rand -hex 32`, then `printf '%s' "$NEW" | npx vault kek-wrap` with the plane's `VAULT_KMS_KEY_ID`, `VAULT_DEPLOY_PLANE`, and `FLY_APP_NAME`. Wrap the old KEK the same way if you only have it raw.
2. Set previous, then current, in one deploy so no process boots with the new KEK alone:

```bash
fly secrets set VAULT_KEK_PREVIOUS_WRAPPED=<old blob> VAULT_KEK_WRAPPED=<new blob> -a botpasses-prod
```

3. Confirm `/health` is 200 and `kek_previous_loaded` appears in the boot log.
4. Re-wrap the rest offline so no org stays on the old KEK waiting for its next request:

```bash
export DATABASE_URL=...   # Neon direct
export VAULT_KEK=<old raw, or unwrap via KMS first>
export VAULT_KEK_NEW=<new raw>
npx vault kek-rotate
```

   `kek-rotate` tries unwrap-with-new then unwrap-with-old per org and skips rows the running process already moved. Re-run the same old+new pair after a crash. Without `VAULT_KEK_NEW` it generates a fresh key, which is only right when step 2 has not happened yet.
5. Check the database: every `orgs` row and the `identity_keys` row unwrap with the new KEK (`kek-rotate` reports `rewrapped=0 skipped=<orgs>`).
6. `fly secrets unset VAULT_KEK_PREVIOUS_WRAPPED -a botpasses-prod` and retire the old CMK key version.

Raw-KEK planes (before the KMS cutover) use `VAULT_KEK_PREVIOUS` and `VAULT_KEK` in place of the wrapped pair.
