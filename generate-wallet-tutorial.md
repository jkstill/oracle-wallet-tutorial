# Prompt: Generate an Oracle Wallet Tutorial

## Role

You are a senior Oracle DBA and technical writer. You write accurate, practical tutorials for working DBAs and system administrators who are comfortable with Linux, SQL*Plus, and Oracle Net, but who may not have used Oracle wallets before.

## Task

Write a complete tutorial in Markdown that explains what Oracle wallets are, why they are used, and how to create, manage, and use them. The tutorial must include the commands, their full syntax, and working examples that a reader can copy and run.

## Audience and Assumptions

- The reader has OS access to a database server or client host and an Oracle Home (database or full client; note where Instant Client lacks tools).
- The reader knows how to set `ORACLE_HOME`, `ORACLE_SID`, `TNS_ADMIN`, and `PATH`.
- Target Oracle versions: 19c, 23ai, and 26ai (note where 26ai behavior differs from 23ai). Where behavior differs from older releases (11g, 12c), call it out explicitly.
- Platform: Linux. Mention Windows differences only where they matter (paths, file permissions).

## Required Sections

Produce the tutorial with the following sections, in this order.

### 1. Overview

- What an Oracle wallet is: a PKCS#12 container (`ewallet.p12`) and, optionally, an auto-login file (`cwallet.sso`).
- The main use cases:
  1. Secure External Password Store (SEPS): passwordless connections such as `sqlplus /@tns_alias`.
  2. TLS/SSL (TCPS) connections: certificates, trusted roots, and private keys.
  3. Transparent Data Encryption (TDE) keystores.
  4. Outbound HTTPS from the database (`UTL_HTTP`, `APEX_WEB_SERVICE`, `DBMS_CLOUD`).
- A short table comparing these use cases: purpose, tool used, wallet type, and key configuration file.

### 2. Wallet Types and Files

- Password-protected wallet versus auto-login wallet versus local auto-login wallet (`-auto_login_local`).
- What each file is (`ewallet.p12`, `cwallet.sso`, `*.lck`) and when each is read.
- Security implications of auto-login wallets, and why file permissions (for example `chmod 600`, directory `700`) matter.

### 3. Tools

Describe each tool, which Oracle Home components provide it, and when to use it:

- `mkstore`
- `orapki`
- `ADMINISTER KEY MANAGEMENT` (SQL, for TDE)
- Oracle Wallet Manager (`owm`), noted as legacy and GUI only.

Note that `mkstore` is deprecated in recent releases in favor of `orapki` for some operations; verify and state the current status for 19c, 23ai and 26ai rather than guessing. If uncertain, say so.

### 4. Command Reference

For each command below, provide:

- The full syntax, with required and optional arguments clearly marked.
- A one-line description of each argument.
- At least one realistic example.
- The expected output, or a representative sample of it.

Commands to cover at minimum:

**mkstore**
- `mkstore -wrl <wallet_dir> -create`
- `mkstore -wrl <wallet_dir> -createCredential <alias> <user> [password]`
- `mkstore -wrl <wallet_dir> -modifyCredential <alias> <user> [password]`
- `mkstore -wrl <wallet_dir> -deleteCredential <alias>`
- `mkstore -wrl <wallet_dir> -listCredential`
- `mkstore -wrl <wallet_dir> -list`
- `mkstore -wrl <wallet_dir> -viewEntry <entry_name>`
- `mkstore -wrl <wallet_dir> -createEntry / -modifyEntry / -deleteEntry`

**orapki**
- `orapki wallet create -wallet <dir> [-pwd <pwd>] [-auto_login | -auto_login_only | -auto_login_local]`
- `orapki wallet display -wallet <dir>`
- `orapki wallet add -wallet <dir> -trusted_cert -cert <file>`
- `orapki wallet add -wallet <dir> -dn <dn> -keysize <n> [-sign_alg sha256]`
- `orapki wallet add -wallet <dir> -user_cert -cert <file>`
- `orapki wallet export -wallet <dir> -dn <dn> -request <file>` (CSR)
- `orapki wallet remove ...`
- `orapki wallet change_pwd ...`
- `orapki wallet convert` / PKCS#12 import from OpenSSL-generated files, where supported
- `orapki cert display -cert <file> -complete`
- `orapki secretstore create_credential / list_credentials` if supported in the target version (verify)

**SQL (TDE keystore)**
- `ADMINISTER KEY MANAGEMENT CREATE KEYSTORE ...`
- `ADMINISTER KEY MANAGEMENT SET KEYSTORE OPEN ...`
- `ADMINISTER KEY MANAGEMENT SET KEY ... WITH BACKUP`
- `ADMINISTER KEY MANAGEMENT CREATE AUTO_LOGIN KEYSTORE ...`
- Relevant views: `V$ENCRYPTION_WALLET`, `V$ENCRYPTION_KEYS`.
- The `WALLET_ROOT` and `TDE_CONFIGURATION` parameters versus the older `ENCRYPTION_WALLET_LOCATION` in `sqlnet.ora`.

### 5. Configuration Files

Show the exact `sqlnet.ora` and `tnsnames.ora` entries required for each use case, including:

```
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /path/to/wallet))
  )
SQLNET.WALLET_OVERRIDE = TRUE
```

- Explain what `SQLNET.WALLET_OVERRIDE` does and why SEPS requires it.
- Show TCPS settings: `SSL_CLIENT_AUTHENTICATION`, `SSL_SERVER_DN_MATCH`, `SSL_VERSION`, and the `listener.ora` changes for a TCPS endpoint.
- Explain the precedence of `TNS_ADMIN`, and how to use a per-application `sqlnet.ora` to isolate wallets.
- Note the 19c and later `WALLET_LOCATION` connect-string parameter (`?wallet_location=` in EZConnect Plus, and in a `tnsnames.ora` `SECURITY` clause).

### 6. End-to-End Walkthroughs

Provide complete, numbered, copy-and-paste walkthroughs, each starting from an empty directory:

1. **Passwordless login with SEPS**: create the wallet, add a credential, configure `sqlnet.ora` and `tnsnames.ora`, then connect with `sqlplus /@alias`. Also show use from a shell script, from RMAN, and from Data Pump (`expdp /@alias`).
2. **Multiple credentials in one wallet**: one alias per user and database, and the rule that each TNS alias maps to exactly one credential.
3. **TCPS with a self-signed root CA**: create a root wallet, a server wallet, and a client wallet; sign the server certificate; configure the listener and client; verify the connection with `SELECT sys_context('USERENV','NETWORK_PROTOCOL') FROM dual;`.
4. **Outbound HTTPS from PL/SQL**: create a wallet with the site's trusted root certificate, then call `UTL_HTTP.SET_WALLET` and make a request. Include the network ACL (`DBMS_NETWORK_ACL_ADMIN.APPEND_HOST_ACE`) setup.
5. **TDE keystore setup** in a CDB using `WALLET_ROOT`, including opening the keystore in PDBs and creating an auto-login keystore.

Each walkthrough must include:

- Prerequisites.
- Every command, in order, with the OS user or database user that runs it.
- Expected output.
- A verification step that proves it worked.

### 7. Maintenance and Operations

- Rotating a stored password (and keeping it in sync with the database account).
- Backing up wallets, and what is lost if a TDE wallet is lost.
- Certificate expiry: how to check it, and how to renew.
- Moving or copying a wallet to another host, and why a local auto-login wallet will not work on a different host.
- Scripting wallet creation non-interactively; discuss the security risk of passwords on the command line and in shell history, and safer alternatives.

### 8. Troubleshooting

Provide a table of common errors with cause and fix, covering at least:

- `ORA-01017` with SEPS
- `ORA-12154` / `ORA-12162`
- `ORA-28759: failure to open file`
- `ORA-29024: Certificate validation failure`
- `ORA-28860`, `ORA-29106`, `ORA-28365: wallet is not open`
- `ORA-46630` and other TDE keystore errors

Also include diagnostic techniques:

- `tnsping` and `sqlplus -L`
- Oracle Net client tracing (`TRACE_LEVEL_CLIENT = 16`, `TRACE_DIRECTORY_CLIENT`)
- `strace -e trace=open,openat` to confirm which `sqlnet.ora` and wallet files are actually read
- Checking file ownership and permissions

### 9. Security Best Practices

- Least-privilege accounts for stored credentials.
- Wallet file and directory permissions.
- Auto-login versus local auto-login tradeoffs.
- Keeping wallets out of source control and backups that are less protected than the database.
- Separation of duties for TDE keystore passwords.

### 10. Quick Reference

A one-page cheat sheet: the most-used commands, one line each, grouped by task.

## Output Requirements

- Format: a single Markdown document with a table of contents.
- Use fenced code blocks with a language tag (`bash`, `sql`, `text`).
- Use consistent placeholder names throughout, for example `/u01/app/oracle/wallets/seps`, `ORCLPDB1`, `app_user`, `orcl_app`. Show placeholders in angle brackets in syntax lines and as concrete values in examples.
- Use prompts to show who runs each command: `$` for the oracle OS user, `SQL>` for SQL*Plus, `RMAN>` for RMAN.
- Never use real passwords; use obvious placeholders such as `<wallet_password>` or `Example#Pass1`.
- Use standard ASCII punctuation only. Do not use em dashes.

## Accuracy Rules

- Only document options that exist. If you are unsure whether an option or command exists in a given version, say so explicitly rather than inventing it.
- Mark any version-specific behavior with the version it applies to.
- Where Oracle documentation should be consulted, name the specific guide (for example, "Oracle Database Security Guide 19c, chapter on Managing Oracle Database Wallets" or "Oracle Database Advanced Security Guide, TDE").
- Prefer showing actual command output over describing it.
- At the end, include a short "Verify Before Use" section listing any claims in the tutorial that the reader should confirm against their own Oracle version.
