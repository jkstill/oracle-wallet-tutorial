# Oracle Wallet Tutorial: Test Procedure

This document explains how the claims in `Oracle-Wallet-Tutorial.md` were tested, what each test script checks, what was found, and what could not be tested.

## Test Environment

| Item | Value |
|------|-------|
| Client host | Linux (Oracle Linux 8, UEK 5.15) |
| 19c tools | `/u01/app/oracle/product/19c` (Release Update 19.25; `mkstore` and `orapki` report 19.4.0.0.0) |
| 23ai tools | `/opt/oracle/product/23ai/dbhomeFree` (Oracle Database 23ai Free, SQL*Plus 23.4.0.24.05) |
| 19c database | `db19host.example.com/pdb1.example.com`, 19c RAC, version 19.12.0.0.0 |
| 26ai database | `db26host.example.com/pdb1.example.com`, banner "Oracle AI Database 26ai Enterprise Edition Release 23.26.1.0.0" |
| Database user | `scott`, an ordinary user (CREATE SESSION, RESOURCE; no DBA privileges) |

There was no 26ai client home. 26ai was tested as a database server only, from the 19c and 23ai clients.

## Files

```text
Test-Procedure.md                     this document
tests/lib.sh                          shared settings and helper functions
tests/run-all.sh                      runs every test, saves logs
tests/t01-tool-inventory.sh           which tools and commands each home has
tests/t02-seps-mkstore.sh             SEPS built with mkstore, success and failure cases
tests/t03-seps-orapki-secretstore.sh  SEPS built with 23ai orapki secretstore
tests/t04-pki-certificates.sh         orapki wallets, private CA, CSR, signing, import
tests/t05-diagnostics.sh              tnsping, strace, client tracing
tests/t06-wallet-location.sh          naming the wallet in the connect string
tests/t07-utl-http-acl.sh             UTL_HTTP without a network ACL
tests/.gitignore                      keeps tests/work/ out of git
```

Test wallets, network files, traces and logs are created under `tests/work/`. It is deleted and recreated per test, and ignored by git.

## How to Run

The database defaults in `tests/lib.sh` are placeholders. Set `DB19` and `DB26` to EZConnect strings for your own databases first:

```bash
$ export DB19=db19host.example.com/pdb1.example.com
$ export DB26=db26host.example.com/pdb1.example.com
```

```bash
$ cd tests
$ ./run-all.sh
Password for database user scott:
```

Or run a single test:

```bash
$ DB_PASSWORD='...' ./t02-seps-mkstore.sh
```

Settings can be overridden with environment variables; see the top of `tests/lib.sh`:

| Variable | Default |
|----------|---------|
| `HOME_19C` | `/u01/app/oracle/product/19c` |
| `HOME_23AI` | `/opt/oracle/product/23ai/dbhomeFree` |
| `DB19` | `db19host.example.com/pdb1.example.com` |
| `DB26` | `db26host.example.com/pdb1.example.com` |
| `DB_USER` | `scott` |
| `DB_PASSWORD` | prompted if unset |
| `WALLET_PW` | `Test#Wallet1` (throwaway test wallets only) |

### Handling of Passwords

- The database password is read once (or from `DB_PASSWORD`) and given to `mkstore` and `sqlplus` on standard input, so it does not appear in `ps` output.
- **Exception:** `t03` must put the database password on the `orapki secretstore` command line, because that command has no password prompt (see Findings).
- The wallet password is a fixed throwaway value and is passed on the command line in many tests. Test wallets are deleted at the start of each run.
- After a run, `grep` was used to confirm that the database password does not appear in any script or log.

### Account Lockout

`t02` and `t03` each store a wrong password on purpose and log in once with it, so each run causes a few failed logins for `scott`. Each failure is followed by a successful login, which resets the failed login count, so the account does not reach `FAILED_LOGIN_ATTEMPTS`.

### How Each Test Reports

Each check prints `PASS:` or `FAIL:` with a description. Each script ends with a summary line and exits non-zero if any check failed. `run-all.sh` prints one line per script.

## Results

Run on 2026-12-10:

```text
t01-tool-inventory                   ok   (10 passed, 0 failed)
t02-seps-mkstore                     ok   (44 passed, 0 failed)
t03-seps-orapki-secretstore          ok   (22 passed, 0 failed)
t04-pki-certificates                 ok   (57 passed, 0 failed)
t05-diagnostics                      ok   (20 passed, 0 failed)
t06-wallet-location                  ok   (8 passed, 0 failed)
t07-utl-http-acl                     ok   (4 passed, 0 failed)
```

All checks reflect what was actually observed. Where the tutorial was wrong, the test was written to assert the real behavior and the tutorial was corrected (see [Tutorial Corrections](#tutorial-corrections)).

## The Tests

### t01: Tool Inventory

No database needed. For the 19c and 23ai homes, prints the `mkstore` banner, the `orapki` top-level commands, and the `wallet create` and `wallet display` syntax.

Checks:

- `mkstore` exists and runs in both homes.
- `orapki wallet create` has `-auto_login_local` and `-auto_login_only` in both.
- 19c `orapki` has no `secretstore` command (`Invalid command: secretstore`).
- 23ai `orapki` has `secretstore create_credential` and `list_credentials`.
- 23ai `orapki wallet display` has a new `-details` option.

Also observed: 23ai `orapki wallet create` no longer offers `-compat_v11`; only `-compat_v12`.

### t02: SEPS with mkstore

Runs twice: once with the 19c tools and client, once with the 23ai tools and client. Both runs log in to the 19c and the 26ai database.

Steps and checks:

1. `mkstore -create` (passwords on stdin) creates `ewallet.p12` **and** `cwallet.sso`, mode 600.
2. `-createCredential` for aliases `db19` and `db26`. `-listCredential` shows them without the password. A second credential for the same alias fails with `Credential already exists`. `-list` shows the raw `oracle.security.client.*` entries.
3. `sqlplus /@db19` and `/@db26` log in as `SCOTT` (versions 19.12 and 23.26.1). `/@DB19` also works: the alias match ignores case.
4. Failure cases:

| Case | Result (both clients) |
|------|-----------------------|
| No `SQLNET.WALLET_OVERRIDE` | ORA-01017 |
| `SQLNET.WALLET_OVERRIDE = FALSE` | ORA-01017 |
| `WALLET_LOCATION` points to a missing directory | ORA-12578 |
| Alias not in `tnsnames.ora` | ORA-12154 |
| Alias in `tnsnames.ora` but no credential for it | ORA-01017 |
| EZConnect string that is not stored in the wallet | ORA-01017 |
| Wrong password stored | ORA-01017 |
| `cwallet.sso` removed (password-only wallet) | ORA-12578 |

5. `-modifyCredential` with the correct password fixes the wrong-password case.
6. `-deleteCredential` removes the credential; the login then fails with ORA-01017.

Message text differs by release: the 26ai server words ORA-01017 as "invalid credential or not authorized; logon denied", and the 23ai client words ORA-12578 as "A wallet file was not found or failed to open."

### t03: SEPS with orapki secretstore (23ai)

1. Creates the wallet with `orapki wallet create -auto_login` (password on stdin).
2. `orapki secretstore create_credential` for `db19` and `db26`; duplicate refused with `Credential already exists`.
3. `list_credentials`, `list_entries`, `view_entry` show the expected values.
4. Logs in to both databases with the 19c client and the 23ai client.
5. The 19c and 23ai `mkstore` both read the `orapki`-built wallet, and `orapki secretstore` reads a credential added by `mkstore`.
6. `modify_credential` and `delete_credential` work, confirmed by logging in.
7. Records two behaviors that matter for scripting:
   - `create_credential` without `-password` does **not** prompt. It prints `null` and stores nothing.
   - On an auto-login-only wallet it fails, because it needs `ewallet.p12`.

### t04: PKI and Certificates

No database needed. Runs with the 19c and 23ai tools. Builds the same private CA chain as tutorial walkthrough 6.3.

Checks:

- A short wallet password fails with PKI-01002.
- File sets: password-only (`ewallet.p12`), `-auto_login` and `-auto_login_local` (both files), `-auto_login_only` (`cwallet.sso` only).
- A new wallet has no trusted certificates.
- Self-signed root CA with `-addext_basic_cons CA` has `CA:TRUE` (checked with `openssl`).
- Key pair and CSR: the request appears under "Requested Certificates" and exports as PEM.
- Serial numbers:
  - No serial option: serial 0.
  - `-serial_num 4242`: serial `0x1092` (the value is decimal).
  - `-serial_file` naming a missing file: `PKI-02006: The specified directory does not exist`, which is misleading.
  - `-serial_file` holding `1000`: serial 1001 (`0x3E9`), and the file is updated to `1001`.
- Installing the user certificate:
  - `orapki` accepts it **before** the root CA is trusted.
  - Adding it again gives PKI-04004.
  - After install, the pending request is gone from "Requested Certificates".
- The client wallet trusts the root CA.
- `wallet display -complete` shows no expiry date; neither does 23ai `display -details`. `cert display -summary` shows `Valid Until`. 19c prints it in local time, 23ai in UTC.
- `import_pkcs12` of an OpenSSL-generated key and certificate gives a user certificate.
- `change_pwd`: the old password stops working and the new one works.

### t05: Diagnostics

Runs with the 19c and 23ai clients against the 26ai database.

- `tnsping` prints "Used parameter files:" with the `sqlnet.ora` from `TNS_ADMIN`, and `OK`.
- `strace` of a SEPS login shows it opens the `TNS_ADMIN` `sqlnet.ora` and `tnsnames.ora`, `cwallet.sso`, **and** `ewallet.p12`. The client also tried the per-user `~/.tnsnames.ora`.
- A SEPS login still works with `ewallet.p12` moved away, so only `cwallet.sso` is needed at run time.
- With ADR enabled, `TRACE_DIRECTORY_CLIENT` receives no trace files. With `DIAG_ADR_ENABLED = OFF`, a `cli_<pid>.trc` file is written there and shows the `WALLET_LOCATION` in effect.

### t06: Wallet Location in the Connect String

Runs with the 19c and 23ai clients against the 26ai database. `sqlnet.ora` has `SQLNET.WALLET_OVERRIDE = TRUE` but no `WALLET_LOCATION`.

| Connect string | Result |
|----------------|--------|
| EZConnect `host/service?wallet_location=<dir>` | ORA-12578 |
| tnsnames alias with `(SECURITY = (MY_WALLET_DIRECTORY = <dir>))` | ORA-12578 |
| Plain alias (control) | ORA-12578 |

With `WALLET_LOCATION` in `sqlnet.ora`, an EZConnect string stored as the credential key (`/@db26host.example.com/pdb1.example.com`) logs in.

Conclusion: for SEPS, the wallet must be named in `sqlnet.ora`. The connect-string parameters may still work for TCPS, which could not be tested.

### t07: UTL_HTTP Without a Network ACL

As `scott` on both databases:

- `scott` has no network ACL grants.
- `UTL_HTTP.REQUEST('https://www.oracle.com/')` fails with ORA-29273, and `UTL_HTTP.GET_DETAILED_SQLERRM` returns ORA-24247. The ACL check comes before any wallet is used.
- `UTL_HTTP.SET_WALLET('system:')` raises no error on 19c or 26ai. This is **inconclusive**: the wallet is only used when a request is made, and the ACL blocks the request first.

## Not Tested, and Why

| Area | Reason |
|------|--------|
| TCPS connections (walkthrough 6.3 steps 7 and 8) | Port 2484 is closed on both database hosts, and changing the listener needs OS access to the database servers |
| `SSL_SERVER_DN_MATCH`, `SSL_VERSION`, TLS 1.3 | Same as above |
| TDE keystore (walkthrough 6.5) | Needs `SYSKM` or `SYSDBA` and a restart |
| Network ACL setup and a successful HTTPS call (walkthrough 6.4) | Needs a DBA, and a wallet on the database server |
| `UTL_HTTP.SET_WALLET('system:')` | See t07 |
| RMAN and Data Pump with SEPS | Need `SYSBACKUP` or Data Pump privileges, and a directory object |
| Local auto-login wallet on another host or OS user | Needs a second host or OS account |
| Gradual Database Password Rollover | Needs a profile change (DBA) |
| A 26ai client | No 26ai Oracle Home was available. The 26ai server reports 23.26.1, and both client versions worked with it |

## Tutorial Corrections

These changes were made to `Oracle-Wallet-Tutorial.md` because of the tests:

1. **26ai version:** 26ai reports itself as Release 23.26.1, the 23ai code base. Marked as confirmed.
2. **`orapki secretstore`:** replaced the "not tested" note with the real 23ai syntax. Added that `-password` has no prompt (prints `null` without it), and that it does not work on auto-login-only wallets.
3. **`-serial_file`:** the tutorial passed a file that did not exist, which fails with PKI-02006. Corrected: the file must exist and hold a decimal starting number.
4. **User certificate order:** the tutorial said the CA must be trusted before the user certificate can be added. `orapki` accepts it either way; the tutorial now says to add the root first as good practice, not as a requirement.
5. **Wallet files at run time:** a login opens both files, but only needs `cwallet.sso`. Without `cwallet.sso` it fails with ORA-12578.
6. **Troubleshooting table:** added ORA-12578. Noted the 23ai and later message text for ORA-01017 and ORA-12578, and that ORA-24247 appears inside ORA-29273.
7. **Alias matching:** the credential lookup ignores case, and an EZConnect string can be stored as the credential key.
8. **Section 5.5:** naming the wallet in the connect string does not work for SEPS; `sqlnet.ora` is required.
9. **Expiry dates:** 23ai `display -details` does not show them either. 23ai prints `Valid Until` in UTC.
10. **`~/.tnsnames.ora`:** noted that the client also reads it.
11. **Verify Before Use:** items covered by these tests are marked as tested.
