# Oracle Wallet Tutorial

A practical tutorial on Oracle wallets for DBAs and system administrators, with a test suite that checks the tutorial's claims against real Oracle software.

The tutorial covers:

- Secure External Password Store (SEPS): passwordless logins with `sqlplus /@alias`
- TLS (TCPS) connections with a private certificate authority
- Transparent Data Encryption (TDE) keystores
- Outbound HTTPS from PL/SQL with `UTL_HTTP`
- `mkstore`, `orapki` (including 23ai `orapki secretstore`), and `ADMINISTER KEY MANAGEMENT`
- Configuration files, troubleshooting, and security practices

Target versions are Oracle Database 19c, 23ai, and 26ai on Linux.

## Files

| File | Description |
|------|-------------|
| [Oracle-Wallet-Tutorial.md](Oracle-Wallet-Tutorial.md) | The tutorial |
| [Test-Procedure.md](Test-Procedure.md) | How the tutorial was tested, results, and what was not tested |
| [tests/](tests/) | Test scripts (bash) |
| [generate-wallet-tutorial.md](generate-wallet-tutorial.md) | The AI prompt used to generate the first draft of the tutorial |
| [LICENSE](LICENSE) | MIT License |

## What Was Tested

The `mkstore`, `orapki`, SEPS, and diagnostic sections were tested with the 19c and 23ai tools against a 19c database and a 26ai database: 7 scripts, 165 checks. Testing found and corrected several errors in the first draft. `Test-Procedure.md` lists them.

These were **not** tested end to end, because they need DBA or server access:

- TCPS connections
- TDE keystore setup
- Network ACL setup for `UTL_HTTP`
- RMAN and Data Pump with SEPS

Output in the untested walkthroughs is marked "representative". The "Verify Before Use" list at the end of the tutorial collects anything you should check against your own Oracle version.

## Running the Tests

Requirements:

- Linux, bash, `openssl`, and `strace`
- An Oracle Home with `mkstore`, `orapki`, `sqlplus`, and `tnsping` (Database Home or full Client; Instant Client does not include the wallet tools)
- For the database tests: an ordinary database user on one or two databases. No DBA privileges are needed.

```bash
export HOME_19C=/u01/app/oracle/product/19c
export HOME_23AI=/opt/oracle/product/23ai/dbhomeFree
export DB19=db19host.example.com/pdb1.example.com
export DB26=db26host.example.com/pdb1.example.com
export DB_USER=scott

cd tests
./run-all.sh
```

`run-all.sh` prompts once for the database password and passes it to the tools on standard input, not on the command line. Test wallets, logs, and traces go in `tests/work/`, which git ignores. See [Test-Procedure.md](Test-Procedure.md) for details on each test.

## License

MIT. See [LICENSE](LICENSE).
