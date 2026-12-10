# Oracle Wallets: A Practical Tutorial

Target versions: Oracle Database 19c, 23ai, and 26ai. Platform: Linux.

A note on sources: the `mkstore` and `orapki` output in this tutorial was captured from a real 19c Oracle Home (19.25 Release Update, tools report version 19.4.0.0.0). The SEPS, certificate, and diagnostic behavior was then tested with the 19c and 23ai (23.4) tools against a 19c database and a 26ai database; see `Test-Procedure.md` and the scripts in `tests/`. The TCPS, TDE, and HTTPS walkthroughs could not be tested end to end, and SQL output in them is labeled as representative. Items you should confirm against your own version are collected in [Verify Before Use](#verify-before-use).

## Table of Contents

1. [Overview](#1-overview)
2. [Wallet Types and Files](#2-wallet-types-and-files)
3. [Tools](#3-tools)
4. [Command Reference](#4-command-reference)
5. [Configuration Files](#5-configuration-files)
6. [End-to-End Walkthroughs](#6-end-to-end-walkthroughs)
7. [Maintenance and Operations](#7-maintenance-and-operations)
8. [Troubleshooting](#8-troubleshooting)
9. [Security Best Practices](#9-security-best-practices)
10. [Quick Reference](#10-quick-reference)
11. [Verify Before Use](#verify-before-use)

## Conventions

| Item | Value used in examples |
|------|------------------------|
| Wallet base directory | `/u01/app/oracle/wallets` |
| SEPS wallet | `/u01/app/oracle/wallets/seps` |
| PDB / service | `ORCLPDB1` / `orclpdb1` |
| Application user | `app_user` |
| TNS alias | `orcl_app` |
| Database host | `dbhost01.example.com` |
| Example wallet password | `Example#Pass1` |

Prompts show who runs a command:

- `$` the `oracle` OS user (or the application OS user, where stated)
- `SQL>` SQL*Plus
- `RMAN>` RMAN

Syntax lines use `<angle_brackets>` for values you supply and `[square_brackets]` for optional parts.

---

## 1. Overview

An Oracle wallet is a directory holding a password-protected PKCS#12 file, `ewallet.p12`, and optionally an auto-login file, `cwallet.sso`. A wallet can store:

- X.509 certificates and their private keys (user certificates)
- Trusted root and intermediate CA certificates
- Secrets, such as database usernames and passwords (the Secret Store)
- TDE master encryption keys (when used as a TDE keystore)

### Main Use Cases

1. **Secure External Password Store (SEPS)**. The wallet stores a username and password for a TNS alias. Scripts connect with `sqlplus /@orcl_app` and no password appears in the script, the environment, or the process list.
2. **TLS (TCPS) connections**. The server wallet holds the server certificate and private key. The client wallet holds the trusted CA certificate, and also a client certificate if mutual TLS is used.
3. **Transparent Data Encryption (TDE)**. The keystore holds the master encryption keys that protect tablespace and column encryption keys.
4. **Outbound HTTPS from the database**. `UTL_HTTP`, `APEX_WEB_SERVICE`, and `DBMS_CLOUD` need a wallet holding the trusted CA certificates of the remote sites.

### Comparison

| Use case | Purpose | Main tool | Wallet type | Key configuration |
|----------|---------|-----------|-------------|-------------------|
| SEPS | Passwordless logins | `mkstore` (`orapki secretstore` in 23ai+) | Auto-login | Client `sqlnet.ora`: `WALLET_LOCATION`, `SQLNET.WALLET_OVERRIDE` |
| TCPS | Encrypted, authenticated network traffic | `orapki` | Auto-login (server), auto-login or password (client) | `sqlnet.ora`, `listener.ora`, `tnsnames.ora` |
| TDE | Encryption keys at rest | `ADMINISTER KEY MANAGEMENT` | Password-based, plus optional auto-login | `WALLET_ROOT`, `TDE_CONFIGURATION` init parameters |
| Outbound HTTPS | Trust remote web servers | `orapki` | Auto-login | `UTL_HTTP.SET_WALLET`, network ACLs |

---

## 2. Wallet Types and Files

### Wallet Types

| Type | Files | How it opens | Portable to another host? |
|------|-------|--------------|---------------------------|
| Password-protected | `ewallet.p12` | Only when the wallet password is supplied | Yes |
| Auto-login | `ewallet.p12` + `cwallet.sso` | Automatically, by any process that can read `cwallet.sso` | Yes |
| Local auto-login | `ewallet.p12` + `cwallet.sso` | Automatically, but only on the host and by the OS user that created it | No |
| Auto-login only | `cwallet.sso` only | Automatically; no password file exists | Yes |

### Files

| File | Purpose | When it is read |
|------|---------|-----------------|
| `ewallet.p12` | PKCS#12 store, encrypted with the wallet password | By tools that change the wallet (`mkstore`, `orapki`), and by the database for a password-based TDE keystore. Oracle Net also opens it at login when present, but does not need it. |
| `cwallet.sso` | Obfuscated copy of the wallet that opens without a password | By Oracle Net and the database at run time (SEPS, TCPS, `UTL_HTTP`, auto-login TDE). Required for SEPS: without it the login fails with ORA-12578. |
| `*.lck` | Lock files created by the tools in 19c | During updates; safe to leave in place |

Captured from 19c after `orapki wallet create -auto_login`:

```text
$ ls -l /u01/app/oracle/wallets/seps
-rw------- 1 oracle oinstall 270 Dec  8 08:19 cwallet.sso
-rw------- 1 oracle oinstall   0 Dec  8 08:19 cwallet.sso.lck
-rw------- 1 oracle oinstall 225 Dec  8 08:19 ewallet.p12
-rw------- 1 oracle oinstall   0 Dec  8 08:19 ewallet.p12.lck
```

### Security Implications

`cwallet.sso` is not encrypted with a secret that only you know. **Anyone who can read `cwallet.sso` can use every credential and private key in the wallet.** File permissions are therefore the real protection:

```bash
$ chmod 700 /u01/app/oracle/wallets/seps
$ chmod 600 /u01/app/oracle/wallets/seps/*
```

The 19c tools already create files with mode `600`, but they do not change the directory permissions, and copying files (for example with `cp` or `scp` without `-p`) can widen them.

A local auto-login wallet limits the damage if the files are copied, because the copy will not open on another host or as another OS user.

---

## 3. Tools

| Tool | Provided by | Use it for |
|------|-------------|------------|
| `mkstore` | Database Home and full Client (Administrator install). Not in Instant Client. | Secret Store: SEPS credentials and generic secret entries |
| `orapki` | Database Home and full Client. Not in Instant Client. | Creating wallets, certificates, CSRs, signing, import and export |
| `ADMINISTER KEY MANAGEMENT` | SQL, in the database | All TDE keystore operations |
| Oracle Wallet Manager (`owm`) | Database Home and full Client | Legacy Java GUI. Avoid for new work; everything it does is available in `orapki` and `mkstore`. |

If you only have Instant Client on a host, create the wallet on a host that has a full Oracle Home and copy it over. Use a regular auto-login wallet (not local auto-login) for this, since a local auto-login wallet will not open on the new host.

### Status of `mkstore`

- **19c and 21c**: `mkstore` is fully supported. `orapki` in 19c and 21c has no `secretstore` command; this was confirmed on this system (`Invalid command: secretstore`).
- **23ai**: Oracle deprecated `mkstore` and added `orapki secretstore` commands to replace it. Tested with 23ai Free (23.4): both `mkstore` and `orapki secretstore` are present and work, and each reads wallets written by the other.
- **26ai**: 26ai is the 23ai code base; a 26ai database reports "Release 23.26.1.0.0". Expect the 23ai tools. A 26ai client home was not available for testing.

Run `orapki help` in your own Oracle Home to see what is available.

---

## 4. Command Reference

Most commands prompt for the wallet password if you leave `-pwd` (orapki) or the password argument (mkstore) off. Passwords given on the command line are visible in `ps` output and shell history; see [Scripting Wallet Creation](#scripting-wallet-creation-safely).

Add `-nologo` to any `mkstore` or `orapki` command to suppress the banner.

### 4.1 mkstore

General form:

```text
mkstore -wrl <wallet_dir> <command> [arguments] [-nologo]
```

Full usage line, as printed by 19c `mkstore`:

```text
mkstore [-wrl wrl] [-create] [-createSSO] [-createLSSO] [-createALO] [-delete] [-deleteSSO]
        [-list] [-createEntry alias secret] [-viewEntry alias] [-modifyEntry alias secret]
        [-deleteEntry alias] [-createCredential connect_string username password]
        [-listCredential] [-modifyCredential connect_string username password]
        [-deleteCredential connect_string] [-createUserCredential map key <username> password]
        [-modifyUserCredential map key username password] [-deleteUserCredential map key]
        [-help] [-nologo]
```

#### mkstore -create

Creates a new wallet. In 19c and 23ai this creates both `ewallet.p12` and `cwallet.sso`, so the result is an auto-login wallet.

```text
mkstore -wrl <wallet_dir> -create
```

- `-wrl <wallet_dir>`: wallet directory. It is created if it does not exist.

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -create
Oracle Secret Store Tool Release 19.0.0.0.0 - Production
Version 19.4.0.0.0
Copyright (c) 2004, 2024, Oracle and/or its affiliates. All rights reserved.

Enter password:
Enter password again:
```

The password must be at least 8 characters and contain letters combined with numbers or special characters.

#### mkstore -createCredential

Adds a username and password for a connect string.

```text
mkstore -wrl <wallet_dir> -createCredential <connect_string> <username> [password]
```

- `<connect_string>`: the text that follows `@` when you connect, usually a TNS alias. The match ignores case. It can also be an EZConnect string such as `dbhost01.example.com/orclpdb1`, which then works with `sqlplus /@dbhost01.example.com/orclpdb1`.
- `<username>`: database user.
- `[password]`: database user password. Leave it off to be prompted (recommended).

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -createCredential orcl_app app_user
Oracle Secret Store Tool Release 19.0.0.0.0 - Production
Version 19.4.0.0.0
Copyright (c) 2004, 2024, Oracle and/or its affiliates. All rights reserved.

Your secret/Password is missing in the command line
Enter your secret/Password:
Re-enter your secret/Password:
Enter wallet password:
```

The prompts come in this order: database password, database password again, then wallet password. Only one credential is allowed per connect string:

```text
Secret Store error occurred: oracle.security.pki.OracleSecretStoreException: Credential already exists
```

#### mkstore -modifyCredential

Changes the username or password stored for a connect string.

```text
mkstore -wrl <wallet_dir> -modifyCredential <connect_string> <username> [password]
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -modifyCredential orcl_app app_user
```

#### mkstore -deleteCredential

```text
mkstore -wrl <wallet_dir> -deleteCredential <connect_string>
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -deleteCredential orcl_rpt
```

#### mkstore -listCredential

Lists connect strings and usernames. Passwords are not shown.

```text
mkstore -wrl <wallet_dir> -listCredential
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -listCredential -nologo
Enter wallet password:
List credential (index: connect_string username)
2: orcl_rpt rpt_user
1: orcl_app app_user
```

#### mkstore -list

Lists the raw Secret Store entry names. Each credential is stored as three entries with a shared index number.

```text
mkstore -wrl <wallet_dir> -list
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -list -nologo
Enter wallet password:
Oracle Secret Store entries:
oracle.security.client.connect_string1
oracle.security.client.password1
oracle.security.client.username1
```

#### mkstore -viewEntry

Shows the value of one entry. **This displays passwords in clear text** when used on a `password<n>` entry.

```text
mkstore -wrl <wallet_dir> -viewEntry <entry_name>
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -viewEntry oracle.security.client.username1 -nologo
Enter wallet password:
oracle.security.client.username1 = app_user
```

#### mkstore -createEntry, -modifyEntry, -deleteEntry

Manage generic secrets that are not database credentials. These are rarely needed, but some Oracle products store their own entries this way.

```text
mkstore -wrl <wallet_dir> -createEntry <entry_name> <secret>
mkstore -wrl <wallet_dir> -modifyEntry <entry_name> <secret>
mkstore -wrl <wallet_dir> -deleteEntry <entry_name>
```

```text
$ mkstore -wrl /u01/app/oracle/wallets/seps -createEntry app.api.token 'Token#Value1'
```

Avoid modifying the `oracle.security.client.*` entries directly; use the `*Credential` commands.

#### Other mkstore options

| Option | Purpose |
|--------|---------|
| `-createSSO` | Create `cwallet.sso` from an existing `ewallet.p12` |
| `-createLSSO` | Create a local auto-login `cwallet.sso` |
| `-createALO` | Create an auto-login only wallet |
| `-deleteSSO` | Remove `cwallet.sso`, leaving a password-only wallet |
| `-delete` | Delete the wallet |

### 4.2 orapki

General form:

```text
orapki <wallet|cert|crl|help> <command> [arguments] [-nologo]
```

In the 19c help text, `[-option [value]]` means mandatory and `<-option>` means optional.

#### orapki wallet create

```text
orapki wallet create -wallet <dir> [-pwd <pwd>] [-auto_login | -auto_login_local]
orapki wallet create -wallet <dir> -auto_login_only
```

- `-wallet <dir>`: wallet directory. It is created if needed.
- `-pwd <pwd>`: wallet password. Leave it off to be prompted.
- `-auto_login`: also create `cwallet.sso`.
- `-auto_login_local`: create a local auto-login `cwallet.sso`.
- `-auto_login_only`: create only `cwallet.sso`, with no password file.

```text
$ orapki wallet create -wallet /u01/app/oracle/wallets/seps -auto_login
Oracle PKI Tool Release 19.0.0.0.0 - Production
Version 19.4.0.0.0
Copyright (c) 2004, 2024, Oracle and/or its affiliates. All rights reserved.

Enter password:
Enter password again:
Operation is successfully completed.
```

A weak password is rejected:

```text
PKI-01002: Invalid password. Passwords must have a minimum length of eight characters and contain alphabetic characters combined with numbers or special characters.
```

In 19c a new wallet contains no trusted certificates. You add the ones you need.

#### orapki wallet display

```text
orapki wallet display -wallet <dir> [-summary | -complete] [-pwd <pwd>]
```

Without `-pwd`, an auto-login wallet is read through `cwallet.sso`.

```text
$ orapki wallet display -wallet /u01/app/oracle/wallets/server -nologo
Requested Certificates:
User Certificates:
Subject:        CN=dbhost01.example.com,O=Example,C=US
Trusted Certificates:
Subject:        CN=Example Root CA,O=Example,C=US
```

`-complete` adds the issuer, serial number, key length, and digests. It does **not** show expiry dates, and neither does the `-details` option added in 23ai; see [Certificate Expiry](#certificate-expiry).

```text
$ orapki wallet display -wallet /u01/app/oracle/wallets/server -complete -nologo
Requested Certificates:
User Certificates:
Subject:        CN=dbhost01.example.com,O=Example,C=US
Issuer:         CN=Example Root CA,O=Example,C=US
Serial Number:  00
Key Length      2048
MD5 digest:     91:7B:AF:3A:0C:5C:FD:DC:7C:04:63:A3:25:E0:DC:7E
SHA digest:     AD:44:F5:84:06:67:EF:36:C4:0F:3C:20:FF:C5:4B:78:74:17:E5:18
...
```

#### orapki wallet add (trusted certificate)

```text
orapki wallet add -wallet <dir> -trusted_cert -cert <file> [-pwd <pwd>]
```

- `-cert <file>`: PEM or DER certificate file.

```text
$ orapki wallet add -wallet /u01/app/oracle/wallets/client -trusted_cert \
    -cert /u01/app/oracle/wallets/ca/rootCA.crt
Operation is successfully completed.
```

#### orapki wallet add (key pair and certificate request)

```text
orapki wallet add -wallet <dir> -dn <dn> -keysize <512|1024|2048|4096|8192|16384>
    [-asym_alg RSA|ECC] [-eccurve <curve>] [-sign_alg sha256|sha384|sha512]
    [-addext_san DNS:<name>[,DNS:<name>...]] [-pwd <pwd>]
```

- `-dn <dn>`: subject distinguished name, for example `"CN=dbhost01.example.com,O=Example,C=US"`.
- `-keysize`: RSA key length. Use 2048 or larger.
- `-sign_alg`: signature algorithm. Use `sha256` or stronger.
- `-addext_san`: Subject Alternative Names. Modern clients check host names against the SAN.

This creates a private key and a pending certificate request inside the wallet.

```text
$ orapki wallet add -wallet /u01/app/oracle/wallets/server \
    -dn "CN=dbhost01.example.com,O=Example,C=US" -keysize 2048 -sign_alg sha256 \
    -addext_san DNS:dbhost01.example.com
Operation is successfully completed.
```

Add `-self_signed -validity <days>` to create a self-signed certificate instead of a request. Add `-addext_basic_cons CA` when creating a CA certificate.

#### orapki wallet add (user certificate)

Installs the signed certificate returned by the CA. Add the issuing CA certificate (and any intermediates) as trusted certificates first. In testing, 19c and 23ai `orapki` accepted the user certificate even with no trusted root in the wallet, but without the chain the wallet cannot present a complete certificate path. Adding the same user certificate twice gives `PKI-04004`.

```text
orapki wallet add -wallet <dir> -user_cert -cert <file> [-pwd <pwd>]
```

```text
$ orapki wallet add -wallet /u01/app/oracle/wallets/server -user_cert \
    -cert /u01/app/oracle/wallets/server/server.crt
Operation is successfully completed.
```

#### orapki wallet export

Exports a certificate request (CSR) or a certificate.

```text
orapki wallet export -wallet <dir> -dn <dn> -request <csr_file> [-pwd <pwd>]
orapki wallet export -wallet <dir> -dn <dn> -cert <cert_file> [-pwd <pwd>]
```

```text
$ orapki wallet export -wallet /u01/app/oracle/wallets/server \
    -dn "CN=dbhost01.example.com,O=Example,C=US" \
    -request /u01/app/oracle/wallets/server/server.csr
Operation is successfully completed.
```

#### orapki cert create (sign a request)

Uses the CA wallet to sign a CSR. This is for test or internal CAs; production certificates normally come from your organization's CA.

```text
orapki cert create -wallet <ca_wallet> -request <csr_file> -cert <cert_file>
    -validity <days> [-serial_num <n> | -serial_file <file>] [-sign_alg sha256] [-pwd <pwd>]
```

- `-serial_num <n>`: serial number, in decimal (`4242` gives serial `0x1092`).
- `-serial_file <file>`: a file that **must already exist** and hold a decimal number. `orapki` adds 1, uses the result as the serial, and writes it back. If the file does not exist, the error is the misleading `PKI-02006: The specified directory does not exist`.

If you leave out both, 19c and 23ai issue serial number `0`. Every certificate signed by one CA should have a unique serial number, so use `-serial_file` when you sign more than one:

```bash
$ echo 1000 > /u01/app/oracle/wallets/ca/serial.txt
$ orapki cert create -wallet /u01/app/oracle/wallets/ca -request server.csr -cert server.crt \
    -validity 825 -sign_alg sha256 -serial_file /u01/app/oracle/wallets/ca/serial.txt
Operation is successfully completed.
$ cat /u01/app/oracle/wallets/ca/serial.txt
1001
```

#### orapki wallet remove

```text
orapki wallet remove -wallet <dir> -dn <dn> -trusted_cert [-pwd <pwd>]
orapki wallet remove -wallet <dir> -dn <dn> -user_cert [-pwd <pwd>]
orapki wallet remove -wallet <dir> -dn <dn> -cert_req [-pwd <pwd>]
orapki wallet remove -wallet <dir> -trusted_cert_all [-pwd <pwd>]
```

```text
$ orapki wallet remove -wallet /u01/app/oracle/wallets/client \
    -dn "CN=Old Root CA,O=Example,C=US" -trusted_cert
```

#### orapki wallet change_pwd

```text
orapki wallet change_pwd -wallet <dir> [-oldpwd <old>] [-newpwd <new>]
```

```text
$ orapki wallet change_pwd -wallet /u01/app/oracle/wallets/seps
Enter wallet password:
Enter New Wallet Password:
Confirm Wallet Password:
Wallet password has been changed.
```

(The prompt text above is representative. The final line was captured.)

#### orapki wallet convert and PKCS#12 import

`convert` rewrites a wallet in a different format, for example to the older 11g or 12c compatible format:

```text
orapki wallet convert -wallet <dir> [-pwd <pwd>] [-compat_v11 | -compat_v12]
```

To bring in a key and certificate created with OpenSSL, package them as PKCS#12 and import:

```text
orapki wallet import_pkcs12 -wallet <dir> [-pwd <pwd>] -pkcs12file <file> [-pkcs12pwd <pwd>]
```

```text
$ openssl pkcs12 -export -inkey app01.key -in app01.crt -out app01.p12
$ orapki wallet import_pkcs12 -wallet /u01/app/oracle/wallets/app01 \
    -pkcs12file app01.p12
orapki command import_pkcs12 executed successfully.
```

Other import and export commands in 19c: `export_trust_chain`, `export_private_key`, `import_private_key`, `jks_to_pkcs12`, and `pkcs12_to_jks`. See `orapki wallet help`.

#### orapki cert display

```text
orapki cert display -cert <file> [-summary | -complete]
```

```text
$ orapki cert display -cert server.crt -summary -nologo
Subject:        CN=dbhost01.example.com,O=Example,C=US
Issuer:         CN=Example Root CA,O=Example,C=US
Valid Until:    Mon Mar 12 08:20:04 PDT 2029
```

#### orapki secretstore (23ai and later)

Not available in 19c or 21c (`Invalid command: secretstore`). These are the 23ai replacements for the `mkstore` credential commands. Syntax, from 23ai `orapki secretstore help`:

```text
orapki secretstore create_credential -wallet <dir> -pwd <wallet_pwd> -connect_string <alias> -username <user> -password <password>
orapki secretstore modify_credential -wallet <dir> -pwd <wallet_pwd> -connect_string <alias> -username <user> -password <password>
orapki secretstore delete_credential -wallet <dir> -pwd <wallet_pwd> -connect_string <alias>
orapki secretstore list_credentials  -wallet <dir> -pwd <wallet_pwd>
orapki secretstore list_entries      -wallet <dir> -pwd <wallet_pwd>
orapki secretstore view_entry        -wallet <dir> -pwd <wallet_pwd> -alias <entry_name>
orapki secretstore create_entry | modify_entry | delete_entry ...
```

```text
$ orapki secretstore list_credentials -wallet /u01/app/oracle/wallets/seps -nologo
Enter wallet password:
List credential (index: connect_string username)
2: orcl_rpt rpt_user
1: orcl_app app_user
```

Tested behavior (23ai Free, 23.4):

- `-pwd` can be left off; the tool then prompts for the wallet password.
- **`-password` cannot be left off.** There is no prompt: the command prints `null` and stores nothing. So the database password must go on the command line, where `ps` can see it. If that matters, use `mkstore`, which reads the password from a prompt or standard input.
- It does not work on an auto-login-only wallet, because it needs `ewallet.p12`.
- `mkstore` and `orapki secretstore` read each other's wallets.

### 4.3 SQL: TDE Keystore

These statements require the `SYSKM` or `ADMINISTER KEY MANAGEMENT` privilege. In a CDB, run them in the root unless noted.

#### Initialization parameters

| Parameter | Description |
|-----------|-------------|
| `WALLET_ROOT` | Static. Base directory for wallets. The TDE keystore goes in `<WALLET_ROOT>/tde`. Introduced in 18c. |
| `TDE_CONFIGURATION` | Dynamic. `KEYSTORE_CONFIGURATION=FILE` for a file-based keystore. Can only be set after `WALLET_ROOT`. |
| `ENCRYPTION_WALLET_LOCATION` (`sqlnet.ora`) | Older method. Deprecated in 19c. Use `WALLET_ROOT` for all new work. |

#### CREATE KEYSTORE

```sql
ADMINISTER KEY MANAGEMENT CREATE KEYSTORE ['<keystore_location>'] IDENTIFIED BY "<keystore_password>";
```

When `WALLET_ROOT` is set, leave out the location.

#### SET KEYSTORE OPEN / CLOSE

```sql
ADMINISTER KEY MANAGEMENT SET KEYSTORE OPEN IDENTIFIED BY "<keystore_password>" [CONTAINER = ALL | CURRENT];
ADMINISTER KEY MANAGEMENT SET KEYSTORE CLOSE IDENTIFIED BY "<keystore_password>" [CONTAINER = ALL | CURRENT];
```

#### SET KEY (create or rotate the master key)

```sql
ADMINISTER KEY MANAGEMENT SET KEY [USING TAG '<tag>'] IDENTIFIED BY "<keystore_password>"
  WITH BACKUP [USING '<backup_identifier>'] [CONTAINER = ALL | CURRENT];
```

`WITH BACKUP` makes a copy of the keystore before the change. It is required for a password-based keystore.

#### CREATE AUTO_LOGIN KEYSTORE

```sql
ADMINISTER KEY MANAGEMENT CREATE [LOCAL] AUTO_LOGIN KEYSTORE FROM KEYSTORE ['<keystore_location>']
  IDENTIFIED BY "<keystore_password>";
```

#### Views

```sql
SELECT con_id, wrl_parameter, status, wallet_type, keystore_mode, fully_backed_up
  FROM v$encryption_wallet;

SELECT con_id, key_id, tag, creation_time, activation_time
  FROM v$encryption_keys;
```

`STATUS` values you will see: `NOT_AVAILABLE`, `CLOSED`, `OPEN_NO_MASTER_KEY`, `OPEN`.

---

## 5. Configuration Files

### 5.1 SEPS client: sqlnet.ora

```text
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /u01/app/oracle/wallets/seps))
  )
SQLNET.WALLET_OVERRIDE = TRUE
```

- `WALLET_LOCATION` tells Oracle Net where the wallet is.
- `SQLNET.WALLET_OVERRIDE = TRUE` tells the client to use the wallet's stored credentials when a connect is made with no username or password (`/@alias`). Without it, the wallet may be opened for TLS but the stored credentials are ignored, and the login fails with `ORA-01017`.

**Important**: `SQLNET.WALLET_OVERRIDE = TRUE` affects every `/@alias` connection that uses this `sqlnet.ora`. Do not set it in a database server's shared `sqlnet.ora` unless you intend that, because it changes behavior for every program using that Oracle Home, including any that rely on another form of external authentication. Use a separate `TNS_ADMIN` (see 5.4).

### 5.2 SEPS client: tnsnames.ora

The alias must exactly match the connect string stored in the wallet.

```text
orcl_app =
  (DESCRIPTION =
    (ADDRESS = (PROTOCOL = TCP)(HOST = dbhost01.example.com)(PORT = 1521))
    (CONNECT_DATA = (SERVICE_NAME = orclpdb1))
  )
```

### 5.3 TCPS

**Server `sqlnet.ora`** (in the `TNS_ADMIN` used by the database and listener):

```text
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /u01/app/oracle/wallets/server))
  )
SSL_CLIENT_AUTHENTICATION = FALSE
SSL_VERSION = 1.2
```

**Server `listener.ora`**:

```text
SSL_CLIENT_AUTHENTICATION = FALSE

WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /u01/app/oracle/wallets/server))
  )

LISTENER =
  (DESCRIPTION_LIST =
    (DESCRIPTION =
      (ADDRESS = (PROTOCOL = TCP)(HOST = dbhost01.example.com)(PORT = 1521))
      (ADDRESS = (PROTOCOL = TCPS)(HOST = dbhost01.example.com)(PORT = 2484))
    )
  )
```

**Client `sqlnet.ora`**:

```text
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /u01/app/oracle/wallets/client))
  )
SSL_CLIENT_AUTHENTICATION = FALSE
SSL_SERVER_DN_MATCH = TRUE
SSL_VERSION = 1.2
```

**Client `tnsnames.ora`**:

```text
orcl_tls =
  (DESCRIPTION =
    (ADDRESS = (PROTOCOL = TCPS)(HOST = dbhost01.example.com)(PORT = 2484))
    (CONNECT_DATA = (SERVICE_NAME = orclpdb1))
    (SECURITY = (SSL_SERVER_CERT_DN = "CN=dbhost01.example.com,O=Example,C=US"))
  )
```

| Parameter | Meaning |
|-----------|---------|
| `SSL_CLIENT_AUTHENTICATION` | `TRUE` requires the client to present a certificate (mutual TLS). `FALSE` encrypts and authenticates only the server. |
| `SSL_SERVER_DN_MATCH` | `TRUE` makes the client check that the server certificate belongs to the host it meant to reach. Without it, any certificate signed by a trusted CA is accepted. |
| `SSL_SERVER_CERT_DN` | The exact DN to expect. Setting it explicitly avoids depending on version-specific matching rules. |
| `SSL_VERSION` | Allowed TLS versions. `1.2` for 19c. 23ai adds TLS 1.3 support. |

Setting `SSL_CLIENT_AUTHENTICATION = FALSE` in `listener.ora` as well as `sqlnet.ora` is a common source of confusion. The listener reads its own file, so it must be set there for the listener's TCPS endpoint.

### 5.4 TNS_ADMIN and Isolating Wallets

Oracle Net looks for `sqlnet.ora` and `tnsnames.ora` in the directory named by `TNS_ADMIN`, and falls back to `$ORACLE_HOME/network/admin` when it is not set. In testing, the 19c and 23ai clients also read a per-user `~/.tnsnames.ora` if one exists. Do not rely on memory for the full search order on your version; confirm it with `strace` (see [Troubleshooting](#8-troubleshooting)).

Give each application its own `TNS_ADMIN` so a SEPS `sqlnet.ora` never affects other software in the same Oracle Home:

```text
/u01/app/oracle/wallets/seps/        wallet files
/u01/app/oracle/tns/app/sqlnet.ora   points to the wallet above
/u01/app/oracle/tns/app/tnsnames.ora contains orcl_app
```

```bash
$ export TNS_ADMIN=/u01/app/oracle/tns/app
$ sqlplus /@orcl_app
```

### 5.5 Wallet Location in the Connect String (19c and later)

From 19c you can name a wallet in the connect string instead of `sqlnet.ora`.

**This does not work for SEPS.** In testing with the 19c and 23ai clients, with `SQLNET.WALLET_OVERRIDE = TRUE` but no `WALLET_LOCATION` in `sqlnet.ora`, both forms below failed with `ORA-12578` for a `/@alias` login, even with a matching credential in the wallet. For SEPS, put `WALLET_LOCATION` in `sqlnet.ora`. The forms below are for TCPS; they were not tested with TCPS here.

EZConnect Plus:

```bash
$ sqlplus app_user@"tcps://dbhost01.example.com:2484/orclpdb1?wallet_location=/u01/app/oracle/wallets/client&ssl_server_cert_dn=\"CN=dbhost01.example.com,O=Example,C=US\""
```

`tnsnames.ora`, using the `SECURITY` section:

```text
orcl_tls =
  (DESCRIPTION =
    (ADDRESS = (PROTOCOL = TCPS)(HOST = dbhost01.example.com)(PORT = 2484))
    (CONNECT_DATA = (SERVICE_NAME = orclpdb1))
    (SECURITY =
      (MY_WALLET_DIRECTORY = /u01/app/oracle/wallets/client)
      (SSL_SERVER_CERT_DN = "CN=dbhost01.example.com,O=Example,C=US"))
  )
```

The exact parameter names accepted in EZConnect Plus and in the `SECURITY` section vary between releases. Check the Net Services Reference for your version.

---

## 6. End-to-End Walkthroughs

### 6.1 Passwordless Login with SEPS

**Prerequisites**

- A full Oracle Client or Database Home on the client host (for `mkstore`).
- The database user `app_user` exists and its password is known.
- The client can reach `dbhost01.example.com:1521`.

**Step 1: Create the wallet** (OS user `oracle`)

```bash
$ mkdir -p /u01/app/oracle/wallets/seps
$ chmod 700 /u01/app/oracle/wallets/seps
$ mkstore -wrl /u01/app/oracle/wallets/seps -create -nologo
Enter password:
Enter password again:
```

**Step 2: Add the credential** (OS user `oracle`)

```bash
$ mkstore -wrl /u01/app/oracle/wallets/seps -createCredential orcl_app app_user -nologo
Your secret/Password is missing in the command line
Enter your secret/Password:
Re-enter your secret/Password:
Enter wallet password:
```

**Step 3: Create the network files** (OS user `oracle`)

```bash
$ mkdir -p /u01/app/oracle/tns/app
$ cat > /u01/app/oracle/tns/app/sqlnet.ora <<'EOF'
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA = (DIRECTORY = /u01/app/oracle/wallets/seps))
  )
SQLNET.WALLET_OVERRIDE = TRUE
EOF
$ cat > /u01/app/oracle/tns/app/tnsnames.ora <<'EOF'
orcl_app =
  (DESCRIPTION =
    (ADDRESS = (PROTOCOL = TCP)(HOST = dbhost01.example.com)(PORT = 1521))
    (CONNECT_DATA = (SERVICE_NAME = orclpdb1))
  )
EOF
```

**Step 4: Connect and verify**

```bash
$ export TNS_ADMIN=/u01/app/oracle/tns/app
$ sqlplus -L /@orcl_app
```

```text
SQL> SHOW USER
USER is "APP_USER"
SQL> SELECT sys_context('USERENV','SERVICE_NAME') FROM dual;

SYS_CONTEXT('USERENV','SERVICE_NAME')
--------------------------------------------------------------------------------
orclpdb1
```

(Representative output.)

**Use from a shell script**

```bash
#!/bin/bash
export ORACLE_HOME=/u01/app/oracle/product/19c
export PATH=$ORACLE_HOME/bin:$PATH
export TNS_ADMIN=/u01/app/oracle/tns/app

sqlplus -S -L /@orcl_app <<'EOF'
whenever sqlerror exit failure
set heading off feedback off
select count(*) from user_tables;
exit
EOF
```

**Use from RMAN**

RMAN needs a user with `SYSDBA` or `SYSBACKUP`. Store a separate credential for it, for example alias `orcl_rman` for the CDB service, and add that alias to `tnsnames.ora`:

```bash
$ mkstore -wrl /u01/app/oracle/wallets/seps -createCredential orcl_rman c##bkp_user
$ rman target /@orcl_rman
```

The user must be granted `SYSBACKUP` (or `SYSDBA`) and be in the password file. RMAN connects to the target with `SYSDBA` by default; to use `SYSBACKUP`, give `target '"/@orcl_rman as sysbackup"'`.

**Use from Data Pump**

```bash
$ expdp /@orcl_app directory=DATA_PUMP_DIR dumpfile=app.dmp logfile=app_exp.log schemas=app_user
```

### 6.2 Multiple Credentials in One Wallet

A wallet stores **one** credential per connect string. To store several users for the same database, create one TNS alias per user and database:

```text
orcl_app = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = dbhost01.example.com)(PORT = 1521))
             (CONNECT_DATA = (SERVICE_NAME = orclpdb1)))
orcl_rpt = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = dbhost01.example.com)(PORT = 1521))
             (CONNECT_DATA = (SERVICE_NAME = orclpdb1)))
dev_app  = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = devhost01.example.com)(PORT = 1521))
             (CONNECT_DATA = (SERVICE_NAME = devpdb1)))
```

```bash
$ mkstore -wrl /u01/app/oracle/wallets/seps -createCredential orcl_rpt rpt_user
$ mkstore -wrl /u01/app/oracle/wallets/seps -createCredential dev_app  app_user
$ mkstore -wrl /u01/app/oracle/wallets/seps -listCredential -nologo
Enter wallet password:
List credential (index: connect_string username)
3: dev_app app_user
2: orcl_rpt rpt_user
1: orcl_app app_user
```

**Verify**

```bash
$ sqlplus -S -L /@orcl_rpt <<< 'show user'
USER is "RPT_USER"
```

The two aliases `orcl_app` and `orcl_rpt` resolve to the same database. The wallet tells them apart by the alias text, not by the target.

### 6.3 TCPS with a Self-Signed Root CA

This builds a private test CA. For production, have your organization's CA sign the server CSR (Step 3) and skip Steps 1 and 2.

All commands in this walkthrough were run on 19c. The `-pwd` values are shown for readability only; leave `-pwd` off to be prompted.

**Prerequisites**

- A 19c or later Database Home on `dbhost01.example.com`.
- A full Client or Database Home on the client host.
- Port 2484 open between client and server.

**Step 1: Create the root CA wallet** (on a secure admin host)

```bash
$ W=/u01/app/oracle/wallets
$ orapki wallet create -wallet $W/ca -pwd 'Example#Pass1'
$ orapki wallet add -wallet $W/ca -dn "CN=Example Root CA,O=Example,C=US" \
    -keysize 2048 -self_signed -validity 3650 -sign_alg sha256 \
    -addext_basic_cons CA -pwd 'Example#Pass1'
Operation is successfully completed.
```

**Step 2: Export the root CA certificate**

```bash
$ orapki wallet export -wallet $W/ca -dn "CN=Example Root CA,O=Example,C=US" \
    -cert $W/ca/rootCA.crt -pwd 'Example#Pass1'
Operation is successfully completed.
```

**Step 3: Create the server wallet and CSR** (on `dbhost01`, OS user `oracle`)

```bash
$ orapki wallet create -wallet $W/server -pwd 'Example#Pass1' -auto_login
$ orapki wallet add -wallet $W/server \
    -dn "CN=dbhost01.example.com,O=Example,C=US" -keysize 2048 -sign_alg sha256 \
    -addext_san DNS:dbhost01.example.com -pwd 'Example#Pass1'
$ orapki wallet export -wallet $W/server \
    -dn "CN=dbhost01.example.com,O=Example,C=US" \
    -request $W/server/server.csr -pwd 'Example#Pass1'
```

**Step 4: Sign the CSR with the root CA** (copy `server.csr` to the CA host)

The serial file must exist before the first use; it holds the last serial number issued.

```bash
$ [ -f $W/ca/serial.txt ] || echo 1000 > $W/ca/serial.txt
$ orapki cert create -wallet $W/ca -request $W/server/server.csr \
    -cert $W/server/server.crt -validity 825 -sign_alg sha256 \
    -serial_file $W/ca/serial.txt -pwd 'Example#Pass1'
Operation is successfully completed.
```

**Step 5: Install the CA and server certificates** (on `dbhost01`)

Add the trusted root before the user certificate. (`orapki` accepted them in either order in testing, but adding the chain first is the documented order.)

```bash
$ orapki wallet add -wallet $W/server -trusted_cert -cert $W/ca/rootCA.crt -pwd 'Example#Pass1'
$ orapki wallet add -wallet $W/server -user_cert -cert $W/server/server.crt -pwd 'Example#Pass1'
$ orapki wallet display -wallet $W/server -nologo
Requested Certificates:
User Certificates:
Subject:        CN=dbhost01.example.com,O=Example,C=US
Trusted Certificates:
Subject:        CN=Example Root CA,O=Example,C=US
```

The "Requested Certificates" list is now empty: the pending request was matched with its signed certificate.

**Step 6: Create the client wallet** (on the client host)

```bash
$ orapki wallet create -wallet $W/client -pwd 'Example#Pass1' -auto_login
$ orapki wallet add -wallet $W/client -trusted_cert -cert rootCA.crt -pwd 'Example#Pass1'
$ orapki wallet display -wallet $W/client -nologo
Requested Certificates:
User Certificates:
Trusted Certificates:
Subject:        CN=Example Root CA,O=Example,C=US
```

**Step 7: Configure the server**

Apply the server `sqlnet.ora` and `listener.ora` from [section 5.3](#53-tcps), then:

```bash
$ lsnrctl stop
$ lsnrctl start
$ lsnrctl status | grep -i tcps
  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcps)(HOST=dbhost01.example.com)(PORT=2484)))
```

(Representative output.)

**Step 8: Configure the client and connect**

Apply the client `sqlnet.ora` and `tnsnames.ora` from [section 5.3](#53-tcps), then:

```bash
$ sqlplus app_user@orcl_tls
```

**Verify**

```sql
SQL> SELECT sys_context('USERENV','NETWORK_PROTOCOL') AS protocol FROM dual;

PROTOCOL
----------
tcps
```

(Representative output.)

### 6.4 Outbound HTTPS from PL/SQL

**Prerequisites**

- Run on the **database server** host. The wallet path is read by the database server process, so it must exist on the server and be readable by the `oracle` OS user.
- The remote site's root CA certificate (and any intermediate certificate the site does not send).
- A DBA account to create the network ACL.

**Step 1: Find and save the CA certificate** (OS user `oracle`)

```bash
$ openssl s_client -connect www.example.com:443 -servername www.example.com -showcerts </dev/null
```

The last certificate in the chain printed is usually the intermediate; its `issuer` line names the root. Download that root CA certificate from the CA's site, or from the OS trust store (`/etc/pki/ca-trust/extracted/pem/` on Oracle Linux), and save it as `/u01/app/oracle/wallets/https/root.crt`.

**Step 2: Create the wallet**

```bash
$ orapki wallet create -wallet /u01/app/oracle/wallets/https -auto_login
$ orapki wallet add -wallet /u01/app/oracle/wallets/https -trusted_cert \
    -cert /u01/app/oracle/wallets/https/root.crt
$ orapki wallet display -wallet /u01/app/oracle/wallets/https -nologo
```

**Step 3: Grant network access** (as a DBA, in the PDB)

```sql
SQL> ALTER SESSION SET CONTAINER = ORCLPDB1;
SQL> BEGIN
       DBMS_NETWORK_ACL_ADMIN.APPEND_HOST_ACE(
         host       => 'www.example.com',
         lower_port => 443,
         upper_port => 443,
         ace        => xs$ace_type(
                         privilege_list => xs$name_list('http'),
                         principal_name => 'APP_USER',
                         principal_type => xs_acl.ptype_db));
     END;
     /
```

**Step 4: Make a request** (as `app_user`)

```sql
SQL> SET SERVEROUTPUT ON
SQL> DECLARE
       l_req  UTL_HTTP.req;
       l_resp UTL_HTTP.resp;
     BEGIN
       UTL_HTTP.SET_WALLET('file:/u01/app/oracle/wallets/https', NULL);
       l_req  := UTL_HTTP.BEGIN_REQUEST('https://www.example.com/');
       l_resp := UTL_HTTP.GET_RESPONSE(l_req);
       DBMS_OUTPUT.PUT_LINE('HTTP status: ' || l_resp.status_code);
       UTL_HTTP.END_RESPONSE(l_resp);
     END;
     /
```

**Verify**

```text
HTTP status: 200

PL/SQL procedure successfully completed.
```

(Representative output.)

`NULL` as the second argument to `SET_WALLET` means "open via `cwallet.sso`". If the wallet has no `cwallet.sso`, pass the wallet password instead, which means storing it in code. Prefer the auto-login wallet.

In 23ai, `UTL_HTTP` can also use the operating system's certificate store with `UTL_HTTP.SET_WALLET('system:')`. This was not tested for this tutorial.

### 6.5 TDE Keystore in a CDB Using WALLET_ROOT

**Prerequisites**

- A 19c or later CDB (`ORCL`) with PDB `ORCLPDB1`.
- A maintenance window: `WALLET_ROOT` is static and needs a restart.
- A plan for storing the keystore password and keystore backups away from the database backups.

**Step 1: Create the directory** (OS user `oracle`)

```bash
$ mkdir -p /u01/app/oracle/admin/ORCL/wallet/tde
$ chmod -R 700 /u01/app/oracle/admin/ORCL/wallet
```

**Step 2: Set WALLET_ROOT and restart** (as `SYSDBA` in the CDB root)

```sql
SQL> ALTER SYSTEM SET WALLET_ROOT = '/u01/app/oracle/admin/ORCL/wallet' SCOPE = SPFILE;
SQL> SHUTDOWN IMMEDIATE
SQL> STARTUP
```

For RAC, use `srvctl stop database` and `srvctl start database`, and put `WALLET_ROOT` on shared storage or keep identical copies on every node.

**Step 3: Set TDE_CONFIGURATION**

```sql
SQL> ALTER SYSTEM SET TDE_CONFIGURATION = 'KEYSTORE_CONFIGURATION=FILE' SCOPE = BOTH;
```

**Step 4: Create and open the keystore** (as `SYSKM` or `SYSDBA` in the root)

```sql
SQL> ADMINISTER KEY MANAGEMENT CREATE KEYSTORE IDENTIFIED BY "Tde#Pass1";
keystore altered.

SQL> ADMINISTER KEY MANAGEMENT SET KEYSTORE OPEN IDENTIFIED BY "Tde#Pass1" CONTAINER = ALL;
keystore altered.
```

**Step 5: Create master keys in the root and all open PDBs**

```sql
SQL> ADMINISTER KEY MANAGEMENT SET KEY IDENTIFIED BY "Tde#Pass1"
       WITH BACKUP USING 'initial' CONTAINER = ALL;
keystore altered.
```

To do one PDB only, connect to it and use `CONTAINER = CURRENT`.

**Step 6: Create an auto-login keystore**

```sql
SQL> ADMINISTER KEY MANAGEMENT CREATE AUTO_LOGIN KEYSTORE FROM KEYSTORE
       IDENTIFIED BY "Tde#Pass1";
keystore altered.
```

Use `CREATE LOCAL AUTO_LOGIN KEYSTORE` to limit the auto-login file to this host.

**Verify**

```sql
SQL> SELECT con_id, status, wallet_type, keystore_mode FROM v$encryption_wallet;

    CON_ID STATUS     WALLET_TYPE  KEYSTORE
---------- ---------- ------------ --------
         1 OPEN       PASSWORD     NONE
         2 OPEN       PASSWORD     UNITED
         3 OPEN       PASSWORD     UNITED
```

(Representative output.) After the next restart, `WALLET_TYPE` should show `AUTOLOGIN` and the keystore should be open without any action. Confirm the files exist:

```bash
$ ls -l /u01/app/oracle/admin/ORCL/wallet/tde
cwallet.sso
ewallet.p12
ewallet_<timestamp>_initial.p12
```

**Test encryption**

```sql
SQL> ALTER SESSION SET CONTAINER = ORCLPDB1;
SQL> CREATE TABLESPACE enc_test DATAFILE SIZE 10M ENCRYPTION USING 'AES256' ENCRYPT;
SQL> SELECT tablespace_name, encrypted FROM dba_tablespaces WHERE tablespace_name = 'ENC_TEST';
```

---

## 7. Maintenance and Operations

### Rotating a Stored Password

The database password and the wallet copy must change together.

```sql
SQL> ALTER USER app_user IDENTIFIED BY "New#Pass2";
```

```bash
$ mkstore -wrl /u01/app/oracle/wallets/seps -modifyCredential orcl_app app_user
```

Between these two steps, logins using the wallet fail. To avoid that window, use Gradual Database Password Rollover (the `PASSWORD_ROLLOVER_TIME` profile limit), which lets the old and new passwords both work for a set period. It is available in 21c and was backported to 19c in Release Update 19.12.

If the same credential exists in wallets on several hosts, update all of them. A common way to handle this is to build the wallet once and copy it to each host.

### Backing Up Wallets

- Back up SEPS and TLS wallets with your normal configuration backups. If they are lost, you can recreate them.
- **A lost TDE keystore means lost data.** Without the master key, encrypted tablespaces, encrypted columns, and encrypted RMAN backups cannot be read. Nothing can recover them.
- RMAN does not back up the TDE keystore. Back it up separately, every time the master key changes, and store it apart from the database backups.
- `WITH BACKUP` in `SET KEY` creates a local copy in the same directory. This protects against a failed change, not against losing the disk.

### Certificate Expiry

`orapki wallet display -complete` does not show expiry dates. Export the certificate and display it:

```bash
$ orapki wallet export -wallet /u01/app/oracle/wallets/server \
    -dn "CN=dbhost01.example.com,O=Example,C=US" -cert /tmp/server.crt
$ orapki cert display -cert /tmp/server.crt -summary -nologo
Subject:        CN=dbhost01.example.com,O=Example,C=US
Issuer:         CN=Example Root CA,O=Example,C=US
Valid Until:    Mon Mar 12 08:20:04 PDT 2029
```

Or with OpenSSL, which is easier to script:

```bash
$ openssl x509 -in /tmp/server.crt -noout -enddate
notAfter=Mar 12 15:20:04 2029 GMT
$ openssl x509 -in /tmp/server.crt -noout -checkend $((30*86400)) || echo "Expires within 30 days"
```

To renew, repeat Steps 3 to 5 of [walkthrough 6.3](#63-tcps-with-a-self-signed-root-ca) in a new wallet directory, then switch `WALLET_LOCATION` to it and restart the listener. Building the new wallet beside the old one gives you an easy rollback.

### Moving or Copying a Wallet

```bash
$ scp -p /u01/app/oracle/wallets/seps/{ewallet.p12,cwallet.sso} oracle@apphost02:/u01/app/oracle/wallets/seps/
$ ssh oracle@apphost02 'chmod 700 /u01/app/oracle/wallets/seps; chmod 600 /u01/app/oracle/wallets/seps/*'
```

- A regular auto-login wallet works on the new host.
- A **local auto-login** wallet will not open on another host or as another OS user. On the new host, recreate the local auto-login file from `ewallet.p12` with `mkstore -wrl <dir> -createLSSO` or `orapki wallet create -wallet <dir> -auto_login_local` (you need the wallet password).

### Scripting Wallet Creation Safely

Passwords on the command line can be seen by other users with `ps` while the command runs, and end up in shell history.

Safer approach: read the passwords without echo and pass them on standard input. `printf` is a shell builtin, so its arguments never appear in the process list. This was tested with 19c `mkstore`:

```bash
#!/bin/bash
set -euo pipefail
W=/u01/app/oracle/wallets/seps

read -rs -p "Wallet password: " WPW; echo
read -rs -p "app_user password: " DBPW; echo

printf '%s\n%s\n' "$WPW" "$WPW" | mkstore -wrl "$W" -create -nologo >/dev/null
printf '%s\n%s\n%s\n' "$DBPW" "$DBPW" "$WPW" | \
  mkstore -wrl "$W" -createCredential orcl_app app_user -nologo >/dev/null

unset WPW DBPW
chmod 700 "$W"; chmod 600 "$W"/*
```

For fully unattended runs, read the passwords from a vault or secrets manager instead of from the terminal.

---

## 8. Troubleshooting

### Common Errors

| Error | Likely cause | Fix |
|-------|--------------|-----|
| `ORA-01017: invalid username/password` with `/@alias` (23ai and later servers: "invalid credential or not authorized") | `SQLNET.WALLET_OVERRIDE` missing or `FALSE`; wrong `sqlnet.ora` read; no credential for that alias in the wallet; password changed in the database but not in the wallet | Check `TNS_ADMIN`; run `mkstore -listCredential`; confirm with `strace`; update the credential |
| `ORA-12578: TNS:wallet open failed` (23ai client: "A wallet file was not found or failed to open") | `WALLET_LOCATION` missing from `sqlnet.ora` or pointing to a missing directory; `cwallet.sso` missing | Check `WALLET_LOCATION` in the `sqlnet.ora` actually read; make sure `cwallet.sso` exists and is readable |
| `ORA-12154: could not resolve the connect identifier` | Alias not in the `tnsnames.ora` being read | Check `TNS_ADMIN`; `tnsping <alias>` |
| `ORA-12162: TNS:net service name is incorrectly specified` | Local connection with `ORACLE_SID` unset, often from `sqlplus /` without `@alias` | Add `@alias`, or set `ORACLE_SID` |
| `ORA-28759: failure to open file` | Wallet directory wrong, missing, or not readable by the process (for the listener or database, that is the `oracle` OS user on the server) | Check the path and permissions; make sure `cwallet.sso` exists |
| `ORA-29024: Certificate validation failure` | The wallet does not trust the CA that signed the peer's certificate, or the chain is incomplete | Add the root and any intermediate CA as trusted certificates |
| `ORA-28860: Fatal SSL error` | TLS handshake failed: version or cipher mismatch, or a non-TLS client hitting a TCPS port | Check `SSL_VERSION` on both ends; check you are connecting to the right port and protocol |
| `ORA-29106: Cannot import PKCS #12 wallet` | `UTL_HTTP` could not open the wallet: wrong password, or a format that this release cannot read | Use an auto-login wallet with `NULL` password; recreate with the same release's `orapki` |
| `ORA-29273: HTTP request failed` with `ORA-24247: network access denied by access control list (ACL)` | No ACE for the host and user. `UTL_HTTP.REQUEST` reports ORA-29273; call `UTL_HTTP.GET_DETAILED_SQLERRM` to see ORA-24247 | `DBMS_NETWORK_ACL_ADMIN.APPEND_HOST_ACE` |
| `ORA-28365: wallet is not open` | TDE keystore closed | `ADMINISTER KEY MANAGEMENT SET KEYSTORE OPEN ...`; create an auto-login keystore |
| `ORA-28374: typed master key not found in wallet` | Keystore open, but no master key for this container, or the wrong keystore is in use | `SET KEY` for the container; check `WALLET_ROOT` |
| `ORA-46630: keystore cannot be created at the specified location` | A keystore already exists there | Use the existing keystore, or move it aside after backing it up |

### Diagnostic Techniques

**tnsping and sqlplus -L**

```bash
$ tnsping orcl_app
$ sqlplus -L /@orcl_app
```

`tnsping` shows which `sqlnet.ora` was used ("Used parameter files:"). `-L` makes SQL*Plus try to log in once and exit, instead of prompting again after a failure.

**Oracle Net client tracing**

Add to the client `sqlnet.ora`:

```text
DIAG_ADR_ENABLED = OFF
TRACE_LEVEL_CLIENT = 16
TRACE_DIRECTORY_CLIENT = /tmp/nettrace
TRACE_FILE_CLIENT = cli
TRACE_TIMESTAMP_CLIENT = ON
```

`DIAG_ADR_ENABLED = OFF` is needed for `TRACE_DIRECTORY_CLIENT` to be honored; otherwise trace files go to the ADR directory. Search the trace for `wallet`, `nzos`, and `ntz` lines. Remove tracing when done, because level 16 output is large and can include sensitive details.

**strace: which files are actually read**

```bash
$ strace -f -e trace=open,openat -o /tmp/st.out sqlplus -L /@orcl_app </dev/null
$ grep -E 'sqlnet\.ora|tnsnames\.ora|ewallet|cwallet' /tmp/st.out
```

This settles any question about which `sqlnet.ora` and which wallet were used. Look for `ENOENT` (file not found) and `EACCES` (permission denied) results.

**Ownership and permissions**

```bash
$ ls -ld /u01/app/oracle/wallets/seps
$ ls -l  /u01/app/oracle/wallets/seps
$ id
```

The process that opens the wallet must be able to read it. For a client, that is the user running `sqlplus`. For the listener, database, and `UTL_HTTP`, that is the `oracle` OS user on the database server.

---

## 9. Security Best Practices

- **Least privilege for stored credentials.** A SEPS credential should belong to an account with only the privileges the job needs. Do not store `SYS` or DBA accounts unless the job requires them (for example, RMAN with `SYSBACKUP`, not `SYSDBA`).
- **File and directory permissions.** Wallet directory `700`, files `600`, owned by the OS user that needs them. One wallet per application or OS user, rather than one shared wallet.
- **Auto-login versus local auto-login.** Auto-login is convenient and portable, but a copy of `cwallet.sso` is a working copy of every secret in it. Local auto-login ties the file to one host and OS user. Use it when the wallet does not need to move.
- **Keep wallets out of source control.** Add `*.p12`, `*.sso`, and `*.lck` to `.gitignore`. Check that backups holding wallets are protected at least as well as the database itself.
- **Separation of duties for TDE.** Give the keystore password to security administrators (`SYSKM`), not to everyone with `SYSDBA`. Keep keystore backups separate from database backups. You can store the keystore password in an external store (`IDENTIFIED BY EXTERNAL STORE`) so routine operations do not need it typed in.
- **Use TLS with server DN matching.** `SSL_SERVER_DN_MATCH = TRUE` and an explicit `SSL_SERVER_CERT_DN` prevent connecting to an impostor server that has a certificate from the same CA.
- **Audit.** Wallet contents can be listed with `mkstore -listCredential`. Review stored credentials periodically and remove unused ones.

---

## 10. Quick Reference

### SEPS (mkstore)

```bash
mkstore -wrl <dir> -create                                  # create wallet (auto-login)
mkstore -wrl <dir> -createCredential <alias> <user>         # add credential (prompts)
mkstore -wrl <dir> -modifyCredential <alias> <user>         # change credential
mkstore -wrl <dir> -deleteCredential <alias>                # remove credential
mkstore -wrl <dir> -listCredential                          # list aliases and users
mkstore -wrl <dir> -list                                    # list raw entries
mkstore -wrl <dir> -createLSSO                              # make it local auto-login
sqlplus /@<alias>                                           # connect using the wallet
```

### Wallets and Certificates (orapki)

```bash
orapki wallet create  -wallet <dir> -auto_login             # new auto-login wallet
orapki wallet create  -wallet <dir> -auto_login_local       # new local auto-login wallet
orapki wallet display -wallet <dir> [-complete]             # show contents
orapki wallet add     -wallet <dir> -trusted_cert -cert <f> # add CA certificate
orapki wallet add     -wallet <dir> -dn "<dn>" -keysize 2048 -sign_alg sha256  # key + CSR
orapki wallet export  -wallet <dir> -dn "<dn>" -request <f> # export CSR
orapki wallet add     -wallet <dir> -user_cert -cert <f>    # install signed cert
orapki wallet export  -wallet <dir> -dn "<dn>" -cert <f>    # export cert
orapki wallet remove  -wallet <dir> -dn "<dn>" -trusted_cert # remove CA cert
orapki wallet change_pwd -wallet <dir>                      # change wallet password
orapki wallet import_pkcs12 -wallet <dir> -pkcs12file <f>   # import OpenSSL PKCS#12
orapki cert create    -wallet <ca> -request <csr> -cert <f> -validity <days>  # sign CSR
orapki cert display   -cert <f> -summary                    # show subject, issuer, expiry
```

### TDE (SQL)

```sql
ALTER SYSTEM SET WALLET_ROOT='<dir>' SCOPE=SPFILE;          -- then restart
ALTER SYSTEM SET TDE_CONFIGURATION='KEYSTORE_CONFIGURATION=FILE' SCOPE=BOTH;
ADMINISTER KEY MANAGEMENT CREATE KEYSTORE IDENTIFIED BY "<pwd>";
ADMINISTER KEY MANAGEMENT SET KEYSTORE OPEN IDENTIFIED BY "<pwd>" CONTAINER=ALL;
ADMINISTER KEY MANAGEMENT SET KEY IDENTIFIED BY "<pwd>" WITH BACKUP CONTAINER=ALL;
ADMINISTER KEY MANAGEMENT CREATE AUTO_LOGIN KEYSTORE FROM KEYSTORE IDENTIFIED BY "<pwd>";
SELECT con_id, status, wallet_type FROM v$encryption_wallet;
```

### Diagnostics

```bash
tnsping <alias>                                             # shows parameter files used
sqlplus -L /@<alias>                                        # single login attempt
strace -f -e trace=open,openat -o /tmp/st.out sqlplus -L /@<alias> </dev/null
openssl x509 -in <cert> -noout -enddate                     # certificate expiry
```

### Further Reading

- Oracle Database Security Guide 19c: "Managing Oracle Database Wallets" and "orapki Utility" appendix.
- Oracle Database Security Guide: "Managing the Secure External Password Store for Password Credentials".
- Oracle Database Advanced Security Guide: "Configuring Transparent Data Encryption".
- Oracle Database Net Services Reference: `sqlnet.ora`, `listener.ora`, and `tnsnames.ora` parameters.
- Oracle Database PL/SQL Packages and Types Reference: `UTL_HTTP` and `DBMS_NETWORK_ACL_ADMIN`.
- For 23ai and 26ai, the same guides for those releases, plus the "Deprecated Features" sections of the Upgrade Guide.

---

## Verify Before Use

The following points were not tested for this tutorial, or are known to change between releases. Check them against your own Oracle version.

1. **`orapki secretstore`**: tested with 23ai Free (23.4) only. Later Release Updates may add a password prompt for `-password`. Run `orapki secretstore help` on your home.
2. **26ai clients**: a 26ai database (23.26.1) was tested from 19c and 23ai clients, with no differences found. A 26ai client home was not tested.
3. **`ENCRYPTION_WALLET_LOCATION` and `WALLET_LOCATION` on the server**: deprecated from 19c / 21c in favor of `WALLET_ROOT`. Check whether they are desupported in your release.
4. **`WALLET_ROOT/tls` for database TLS**: in 21c and later the database can find its TLS wallet under `WALLET_ROOT/tls`. Check the Security Guide for your release before relying on it.
5. **TLS 1.3**: `SSL_VERSION = 1.3` support and default versions in 23ai and 26ai.
6. **`SSL_SERVER_DN_MATCH` matching rules**: how the server certificate is matched to the host name or service name changed between releases. Setting `SSL_SERVER_CERT_DN` explicitly avoids the question.
7. **EZConnect Plus and `SECURITY` section parameter names** (`wallet_location`, `MY_WALLET_DIRECTORY`, `ssl_server_cert_dn`) for TCPS. Tested only for SEPS, where they are not used.
8. **`UTL_HTTP.SET_WALLET('system:')`** use of the OS certificate store in 23ai and later. It raised no error on 19c or 26ai, but that proves nothing, because the wallet is only used when a request is made.
9. **Gradual Database Password Rollover** in 19c: confirm your Release Update is 19.12 or later.
10. **SQL output** in walkthroughs 6.1, 6.3, 6.4, and 6.5 is representative, not captured. Column widths and exact values will differ.
11. **`IDENTIFIED BY EXTERNAL STORE`** for TDE: setup steps for the external store differ by release; follow the Advanced Security Guide for your version.
12. **Not tested end to end**: TCPS (walkthrough 6.3 steps 7 and 8), TDE (6.5), network ACL setup and a successful HTTPS call (6.4), RMAN and Data Pump with SEPS, and a local auto-login wallet on another host. See `Test-Procedure.md`.
