# fetchconfig -- Changes

## 9.80

+ SNMP device inventory: a new, model-independent collector reads
  make/model/serial/OS (plus the device's own sysName/sysLocation/sysContact)
  and stack members/FRUs over SNMP (ENTITY-MIB) during a backup and writes them
  to the fetchconfig-web dashboard DB (web schema 2.15), the per-component
  firmware/ROMMON rev to device_inventory_component.fw_version (web schema 2.16)
  and sysName/sysLocation/sysContact to device_inventory (web schema 2.17) where
  the DB has them, and the state + headline to the <dev_id>.status file. Off
  unless an SNMP credential is set (snmp_community or snmp_write_community for
  v1/v2c, snmp_user for v3); independent of the config backup and non-fatal
  unless snmp_fatal=on. An agent that does not answer (wrong community, filtered,
  or unreachable) fails fast after the first probe instead of timing out on
  every request. A device that answers SNMP but has no ENTITY-MIB (e.g.
  Hirschmann classic switches) still gets a one-line headline rather than
  failing -- vendor/model/OS, optionally read from a vendor private MIB via new
  "oid" lines in snmp-profiles.conf. An "override" directive in that file can
  also REPLACE a wrong ENTITY value (e.g. a chipset codename a switch reports as
  its model, like PLANET's "Luton26") from sysDescr or another OID; PLANET is
  now a built-in vendor. A device that reports its identity on an ENTITY "stack"
  entry rather than a chassis (e.g. Zyxel) has that stack entry promoted to a
  chassis so its model/serial/OS are collected; Zyxel is a built-in vendor too.
  Aruba WLAN (enterprise 14823: AOS-8 / Instant APs) is a built-in vendor; its model
  comes from the sysDescr "(MODEL: nnn)" token. The "oid"/"override" rules now also
  apply on the ENTITY-less headline path, and an "oid"/"override" OID ending in ".*"
  is treated as a table-column base and walked (GETNEXT) to its first row, so a MAC-
  or slot-indexed value needs no per-device index; the ".*" walk is opt-in per rule
  and affects no other device. A new "members" directive records one chassis member
  per row of a vendor private-MIB table - e.g. an Aruba virtual controller that lists
  its member APs in AI-AP-MIB aiAPTable - so each member's serial/model/name is
  inventoried like a stack member. String fields are read as text even when they
  contain a non-ASCII byte (e.g. an AP name with an umlaut): the SNMP session
  turns off OCTET STRING hex translation, so such a name is stored as its UTF-8
  text rather than a "0x..." hex string. Many new snmp_* options control it (transport,
  inventory depth, history, a per-device refresh interval -- see README).
  backup_duration_sec now covers the config fetch plus the SNMP read. The
  summary e-mail gains an Inventory column (per device: success/failed/N-A/
  not-due) and an Inventory count table beside the backup statistics;
  "not due" marks an snmp_inventory_interval skip.
+ tools/fc-snmp-inventory.pl: a read-only SNMP inventory probe. It drives the
  same collector the backup uses, so it reports exactly what the inventory
  feature would store (vendor/model/serial/OS, the per-member/part list), plus
  the raw system group and ENTITY-MIB table and -- for onboarding a new device
  or vendor -- which snmp-profiles.conf directive matched. See
  README.fc-snmp-inventory.
+ pw: credential aliases: define a user/pass once (pw: user $U1 name /
  pw: pass $P1 secret) and reference $U1/$P1 as the whole value of any
  user=/pass=/enable=/snmp_* credential, like directory: tags; pass values are
  masked. An unquoted $Name is an alias (an undefined or wrong-kind one is an
  error, never a silent literal); to use a literal starting with $ or \, escape
  the first character (\$ecret) or quote it ("$ecret"). A malformed pw: line
  refuses the run, and new --list-credentials lists and validates the aliases.
+ procurve-snmp: its SNMP options moved to the snmp_* namespace
  (community -> snmp_community, timeout -> snmp_timeout); update affected
  device_table lines.
+ DB history outbox drain is now concurrency- and crash-safe without a lock, so
  two fetchconfig runs may share a repository (e.g. overlapping cron jobs). Each
  spool file is claimed by an atomic rename to <repo>/.db-<pid>-<ts>.draining.<pid>
  before it is read, so exactly one drainer processes a file (no double-apply, and
  no duplicate device_inventory_component rows); a failed drain renames the file
  back and stops in order; a file orphaned by a crashed drainer is reclaimed on a
  later run (dead-PID detection, with the db_max_outbox_days drop as backstop). No
  config or schema change.
+ DEVELOPER-GUIDE: the "Call graph -- core <-> model <-> Abstract" diagram is now
  a vertical layout that renders at full size (was shrunk to unreadable width).
+ CLI: every tool now prints its version with both -V and --version. fetchconfig
  gained -V (alongside -v / --version). fc-snmp-inventory's -V / --script-version
  is now also reachable as --version; its SNMP protocol version keeps -v and its
  long name becomes --snmp-version (was --version). record-session.pl and
  generate_template.pl already accepted -V / --version.
+ Docs: every command-line tool now has a railroad (syntax) diagram of its
  options -- fetchconfig.pl (README), fc-snmp-inventory.pl, and the template
  tools record-session.pl / generate_template.pl (README.generic-model). The
  generic-model template grammar also gained an EBNF listing and a Mermaid
  railroad-ebnf diagram; the doc renderer's Mermaid pin moved to 12.4.1 (matching
  fetchconfig-web). Punctuation across the docs was normalized to ASCII (no
  em-dashes) and spelling to one convention.
+ -P parallel fetch: fixed the work distribution. Workers shared one pipe and read
  it buffered, so one worker's stdio buffer could slurp a chunk (starving the rest)
  and a chunk boundary could split a device id between two workers (a device
  silently skipped or misprocessed) at fleet scale. Workers now pull one whole id
  at a time under an exclusive lock, read unbuffered (fetchconfig::Tools::dequeue).
+ --rename-device-id no longer races an in-flight backup of the same device. A
  fetch releases the device-table lock after parsing, so a rename could move a
  device's files/.status and queue its DB rename while a backup of it was still
  running. The rename now also takes that device's own backup lock (when lock=on)
  and refuses (exit 2, retryable) if a backup holds it.
+ dump_config: a backup is no longer failed when make_path reports a benign error
  for a shared date directory that a concurrent -P worker created at the same
  instant (older File::Path); the directory existing is treated as success.

## 9.78

+ New --rename-device-id --old X --new Y: renames a device id everywhere it is
  used -- the device-table line (only field 2 is rewritten; model, host, options,
  comment and spacing are preserved, via an atomic temp+rename), the on-disk
  backup tree (every dated leaf directory <repo>/YYYYMM/YYYYMMDD/<id>/ and the
  <id>.run.* files in it, plus the repository-root <id>.status/<id>.debug), and,
  when a db: line is set, the backup-history database (UPDATE dev_id across
  backup_current/backup_runs/backup_versions). The new id is validated against the
  device-id rules and refused if it is already in use in the table, on disk, or in
  the DB. The operation holds an exclusive lock on a new "<devices>.lock" sidecar;
  an interrupted rename leaves a .rename-<old>-to-<new>.inprogress journal in the
  repository so re-running resumes it. -T previews every change (and the SQL)
  without writing. Exits 0 done, 1 if the DB change was left queued (DB
  unreachable), 2 on a validation/collision refusal.
+ The DB rename is carried on the existing statistics outbox as a new op=rename
  record, applied by the normal drain (idempotent by WHERE dev_id=old). It needs
  GRANT UPDATE (dev_id) on the three history tables, added on the fetchconfig-web
  side; without it the op stays queued and is reported.
+ New --replay-db-change: drain any pending history-DB operations (queued renames
  or statistics left behind while the DB was down) from every loaded device's
  repository outbox, then exit; no fetching. The catch-up after a DB outage. -T
  reports what is pending. Requires a db: line.
+ Normal runs now take a SHARED lock on each -devices= file (the same
  "<devices>.lock" sidecar) while they parse it, waiting up to 2 s; a run that
  collides with an in-progress rename aborts rather than parse a table mid-change.
  If the sidecar cannot be created (e.g. a read-only directory) the run proceeds
  without locking, so this never breaks an existing deployment.
+ The --rename-device-id report e-mail now uses the same styled frame as the
  backup summary mail (dark header bar with the inline logo and version, white
  card, copyright/version footer) via a new Mailer::build_notice_html, instead of
  a bare HTML list.
+ --rename-device-id now preserves the device-table file's owner, group and mode
  across the atomic rewrite (the temp+rename would otherwise leave it owned by the
  caller, e.g. root under cron, with the default umask mode), so fetchconfig-web
  can still edit the table. A warning is logged if the owner cannot be restored.

## 9.77

+ Per-version line deltas (lines_added/lines_removed on backup_versions): the
  +added/-removed of the ignore-normalized diff against the previous version, so a
  same-size edit no longer reads as 0 B. The live writer computes them from the
  normalized view; --db-backfill fills them too, and UPDATEs existing rows whose
  deltas are still NULL. The two columns are owned by fetchconfig-web 2.12 - the
  engine probes for them and writes them only when present, so an older web side
  keeps working (columns stay unpopulated). Dependency-free line diff; a backfilled
  generic-template device counts raw lines (its template is not loaded).
+ Corrected several documentation issues across DEVELOPER-GUIDE, README and the
  HTML manual (and tidied two older CHANGES entries), found by auditing the docs
  against the code: the per-device pipeline order, the backup/.status on-disk
  paths, model registration, directory-allowlist and exit-code details, the
  per-option mutual-exclusion lists (now including --db-backfill), and a few stale
  notes. No code change.
+ Documentation consolidated into a single manual: the standalone
  fetchconfig-documentation.html/.md was merged into README.html/.md, which is now
  the one styled manual - a deduplicated superset of both. All of the old manual's
  content lives in README: the styled presentation, the command-line/flag reference,
  the full per-model option tables, and a new "Upgrading & compatibility" chapter.
  fetchconfig-documentation.md/.html were removed and "make doc" no longer
  special-cases a second manual. The code-box highlighter now colours all four
  device-table directives (default:/email:/db:/directory:) consistently. The
  plain-text generator (tools/md2html.py) was also fixed: it drops the HTML-only
  hero tiles from the text README, wraps wide description tables to 80 columns,
  and renders the per-model matrix and HTML entities as ASCII. Fixed a Mermaid
  syntax error in the DEVELOPER-GUIDE sequence diagram (a ";" in a message label
  ends the statement) and refreshed the diagram SVG cache so every diagram ships
  pre-rendered. No change to fetchconfig itself.
+ Merged README.generic-model, README.template_engine and README.record-session
  into a single README.generic-model (the generic model and template engine, plus
  the record-session.pl capture tool); the other two files were removed and all
  current references repointed. The styled doc hero now shows the full
  "fetchconfig -- <title>" at one size (no separate small eyebrow), and a stale
  fallback lede on docs without an intro paragraph was dropped. No change to
  fetchconfig itself.
+ Documentation navigation and emphasis styling: DEVELOPER-GUIDE,
  README.generic-model and How-To-add-a-model now group their sidebar nav into
  labelled sections, and DEVELOPER-GUIDE drops its manual section numbers in
  favour of linked cross-references (so renumbering can no longer go stale). A
  few key asides are rendered as note/warning callouts. The plain-text doc
  generator (tools/md2html.py) now renders GitHub-alert markers ("[!NOTE]",
  "[!WARNING]") as clean "NOTE:"/"WARNING:" labels instead of leaking the raw
  marker. No change to fetchconfig itself.
+ Cross-document references now resolve per output format: a relative sibling
  link written as "[X.md](X.md)" in the Markdown becomes a link to X.html in the
  generated HTML and the bare text-twin name "X" in the plain-text version. The
  DEVELOPER-GUIDE document map uses this, so each format points at the file a
  reader of that format can actually open. No change to fetchconfig itself.
+ Removed the DEVELOPER-GUIDE references to the deferred SSH host-key
  verification design (audit finding F3) and its out-of-tree plan file; the
  current host-key behaviour stays documented in the README security section.
  No change to fetchconfig itself.
+ README: added a consolidated "Exit codes" section (one row per mode, plus the
  cross-cutting 255/2 codes) so a script author has every option's return status
  in one place; the per-flag exit lists are unchanged. No change to fetchconfig
  itself.
+ Doc tooling: both doc generators now treat an inline code span as atomic, so a
  literal asterisk run inside backticks (e.g. the password mask) can no longer be
  swallowed by the bold/italic passes -- it was rendering "`****` &rarr; `****`"
  as mangled emphasis in HTML and the wrong asterisk count in the text twin.
  No change to fetchconfig itself.

## 9.76

+ New "--db-backfill": fill the history DB from the backups already on disk -- a
  backup_versions row (sha1 recomputed from the file, identical to a live save)
  and a backup_runs row per stored backup, plus backup_current where missing.
  Idempotent and repeatable; "-T" previews the counts; needs a "db:" line and
  never overwrites a row a live run wrote. Only saved change-events are added --
  the dense run history (unchanged/failed runs) leaves no file to rebuild from.

## 9.75

+ Optional backup-history DB writer (engine side), inert without a "db:" line
  (default: level; DBI/DBD::Pg load only then). Each run records health (one row
  per run) and change history (one row per saved backup, with sha1) to PostgreSQL
  8.2+ via a per-repository write-ahead spool (<repository>/.db-*) drained one
  transaction per file at end of run: the fetch path never waits on the DB, and an
  outage is non-fatal (records buffer and replay). ".status" is unchanged; the DB
  is a separate sink.
+ Each run logs a "-----[DB writer]-----" section with the result ("all N
  record(s) written; outbox empty", or INCOMPLETE with the pending count); the
  summary mail shows it as a status box in the card (green written / red
  incomplete / grey when no "db:" is set). db: keys: db_inst, db_user, db_pass,
  db_host (IPv6-capable), db_connect_timeout (5), db_sslmode (disable),
  db_max_outbox_days (90).
+ Summary mail renders correctly in Outlook (Word engine): the report button is a
  VML button and the status pill a table-cell badge, both behind [if mso] blocks
  (normal styled HTML for every other client). The summary tables use soft zebra
  shading, no cell borders, and border-collapse so Word leaves no inter-row gap to
  paint (the faint 1px seam it drew under darker rows); all clients render it the
  same. The HTML part is now sent quoted-printable (was 8bit) so an MTA can never
  fold a long table-row line past the 998-octet SMTP limit and corrupt the markup.
+ Schema, writer role and grants are owned by fetchconfig-web
  (fetchconfig-web-dbsetup.pl --upgrade); the engine only writes, never DDL. See
  README ("db:") and DEVELOPER-GUIDE.

## 9.74

Note: Several generic-model templates in ./templates are new - please test them
against real hardware and let us know whether they work cleanly. The ones marked
"# Note: DRAFT - please verify on real hardware." especially need confirmation;
those marked "# Note: Verified on real hardware." have already been checked.

+ Generic template engine: new prompt_settle_ms, type_delay_ms and show_cmd
  directives (plus "send show_cmd"), so templates reproduce the SSH-settle,
  slow-typing and show-command options of the Perl models.
+ templates/: new generic-model templates derived from the existing CLI models
  (all except mediant-sbc; web/SNMP models excluded). Each carries a "# Note:"
  line marking it verified or draft; drafts need real-hardware confirmation.
+ generate_template.pl and contrib/windows/generate_template.py scaffold the two
  timing directives as commented TODOs (they cannot be inferred from a capture).
+ Change-report / e-mail diff masking now covers the "password encrypted <hash>"
  form (e.g. Zyxel): the hash is masked, the username and keywords kept.
+ Hirschmann: the re-salted "users passwd ... :v1:<hash>:" field no longer forces
  a save every run - the salt is canonicalized before the changes_only compare
  (keeping the password-derived prefix), so only a real password change is saved.
  New generic-model template directive "canon /PATTERN/REPLACEMENT/" does the same.
+ Generic model: the "trying (generic template)" debug line now also names the
  template (", model <name>"), so the log says which template a backup used.
+ Docs: each shipped template now has a state-machine diagram beside it
  (templates/<name>.md/.html, Mermaid with an ASCII twin and a states table),
  generated from the .tmpl by tools/gen-template-docs.pl (run by "make doc"),
  indexed under "Model state machines" in README.template_engine.
+ templates/integrity.sha1: a SHA-1 manifest of the shipped templates, generated
  by tools/integrity.pl during "make doc" (core Digest::SHA, so it works on AIX),
  so a viewer can tell a stock template from an edited or user-added one.
  Informational only; it does not affect template use.

## 9.73

+ -devices= now finds a relative device-table name in the current directory
  first, then beside fetchconfig.pl (FindBin); an absolute path is used as
  given. A table kept with the script is found from any working directory.

+ Build: "make doc" now launches the Python doc tools through tools/pyrun,
  which selects the host interpreter (python3 on Linux, python on AIX)
  instead of assuming an unversioned "python".

## 9.72

+ Security: the planet model no longer writes the login and enable passwords
  (or the switch's echo of them) to the debug session log. slow_print() types
  credentials one character at a time and never touched the logs, and the
  switch echoes the password back, so with debug=on both landed in clear text
  in <repository>/<dev_id>.debug (mode 0600, but readable by anyone allowed to
  read that file). The passwords and their echoes are now kept out of the log
  (suspend_logs/restore_logs around each send and the read that consumes its
  echo); typing speed and the type_delay option are unchanged. Existing debug
  files from before this fix still contain the passwords - they are overwritten
  on the next run of that device; delete them and rotate any captured password.

+ Model-framework code-review fixes:

  - MikroTik: expect_enable_prompt_paging() called escape_brackets() as a
    package sub (&escape_brackets), which does not exist in the MikroTik
    package and died on every fetch; it now calls the inherited
    $self->escape_brackets().

  - ProCurveSSH: the final-line ANSI strip is now guarded against an empty
    config (matching ProCurve.pm) - a switch that answers the show command
    with nothing but its prompt no longer crashes.

  - JunOS: chat_login() now returns undef (not 1) when the pager-disable
    command fails, so the caller treats it as a login failure instead of
    continuing with a bogus prompt.

  - Generic template model: the template ssh_extra_opts directive is now
    actually passed to the ssh client (it was parsed but ignored); the
    procurve.tmpl directive is written in "-o Key=Value" form to match the
    ProCurveSSH model.

  - mediant-sbc: the prompt_settle_ms option (default 150 ms) is now honoured
    on SSH (drain to idle before matching the prompt), as it already is for
    nexus-ssh and aruba-cx-ssh.

  - Detector: device-table log masking now also masks community= values
    (previously only pass= and enable=).

+ Removed the generic-template prompt_settle directive. It was accepted by
  the template parser and emitted by generate_template, but never consumed by
  the generic engine, whose timing is governed by per-state timeouts and
  fetch_delay. Removed from the parser, both template generators
  (generate_template.pl / .py) and the shipped templates (procurve.tmpl,
  cisco-ios.tmpl). The SSH-model option prompt_settle_ms is a different
  option and is unaffected.

+ Removed dead code: %holding and %started (fetchconfig.pl parallel-fetch
  bookkeeping that was never read) and the unused entry_state() in
  GenericTemplateParser. dump_options() (model::Abstract) is kept as a
  documented debugging helper, with its call left commented out.

+ Fixed the --help text: the --check-template and --template-syntax option
  descriptions were spliced together; each now describes its own option.

+ Windows portability: fetchconfig again starts and runs on native Windows
  for telnet, web-UI and procurve-snmp devices. The SSH models no longer load
  Net::OpenSSH at compile time (Abstract::ssh_open still requires it lazily,
  only when an SSH device is fetched), so a Windows Perl without
  Net::OpenSSH/IO::Pty no longer aborts at startup. On native Windows the SSH
  models are unsupported; backup comparison (-g ... -m) and change-report
  diffs are disabled with a clear error (they need an external diff); -P is
  forced to 1 (no fork); and the lock-file O_NOFOLLOW flag is dropped where
  Fcntl lacks it. Unix/AIX behaviour is unchanged; under Cygwin/WSL
  fetchconfig behaves as on Linux.

## 9.71

+ New DEVELOPER-GUIDE.md / .html: a comprehensive architecture and
  engineering guide (execution model, the per-device pipeline, parallel
  fetch, all data structures, the device-table format, the model API, the
  security mechanisms and deliberate non-mitigations, extension recipes,
  testing and conventions), with an ASCII fetch-pipeline sequence diagram
  and an Abstract-API call graph, for engineers extending fetchconfig. The
  How-To-add-a-model skeleton now sends the password with print_secret()
  (not a raw print, which would reach the .debug log) and cross-references
  the developer guide.

+ debug=on now works for ALL device models. Previously only the SSH, HTTP
  and SNMP models (and a few telnet models) wrote a <dev_id>.debug session
  log; the remaining ~19 telnet models (cisco-ios, cisco-cat, cisco-pix,
  cisco-iosxr, cisco-sg300, dell, junos, fortigate, hirschmann, mikrotik,
  riverstone, acme, parks, mediant, terayon, coriant-8600, 3com-msr,
  tellabs-msr, nec-univerge-ix, dmswitch, cisco-asa, mikrotik) ignored it
  (cisco-asa and mikrotik had the debug attach commented out). A shared
  open_telnet_debug_file() helper (in model::Abstract, mirroring
  open_ssh_debug_file) now attaches the telnet dump_log to a 0600
  <repository>/<dev_id>.debug for every telnet model. Login and enable
  passwords stay out of the log because the models already send them with
  print_secret(), which suspends the log around the send.

+ The helper tools now report the release version and accept -V/--version:
  generate_template.pl and md2html.py gained the option (record-session.pl
  already had it), and every script under tools/ is pinned to the
  fetchconfig version (9.71), so "<tool> --version" always matches the
  package.

+ The "there is no latest config" notice (logged when a freshly added
  device has no previous backup yet) is now logged at info level, not
  error, and appears inside the device's own log block (after the
  -----[dev]----- header) rather than before it. It is the normal
  first-run state, not a failure.

+ record-session.pl: fixed several capture bugs found while porting the
  tool. Secret masking now runs once at end of session on COMPLETE lines,
  so a secret, a -m token, or a typed password split across two network
  reads is masked as a whole instead of leaking (a community that spanned
  a read boundary was being saved as "xxxlic"); the .hex still keeps the
  original per-read framing. Password masking now stops at the Enter even
  when the next command arrives in the same read (it used to mask the
  command too). The .txt render no longer leaks a charset select ("ESC (
  B" shown as "(B"), an escape split across two reads, or telnet
  negotiation bytes. Over telnet the tool now answers option negotiation
  (accepts ECHO/SGA, offers TTYPE/NAWS); the raw IAC bytes stay in the
  .hex so generate_template still detects telnet captures.

+ Documentation build ("make doc"): each *.md now regenerates BOTH its
  .html and its plain-text companion, so the shipped text files no longer
  drift out of sync with the Markdown. The title now comes from a single
  source: each .md's "# fetchconfig -- <Subtitle>" H1 becomes the .html
  <title> "fetchconfig -- <Subtitle>" and the text's first line
  "fetchconfig -- <Subtitle>". The four docs whose H1 used a different
  wording were normalised to this format. DEVELOPER-GUIDE now ships a
  plain-text version too, and md2html.py's text renderer drops HTML comment
  blocks (the <!--MERMAID--> diagram sources) so only the readable ASCII
  diagrams remain in the text. CHANGES and DEPENDENCIES are now kept as
  .md too (CHANGES.md, DEPENDENCIES.md), with their text and .html forms
  generated the same way. Every shipped .md source is pure 7-bit ASCII.

+ Styled HTML documentation (new tools/render-doc.py): the .html docs now render
  as a sidebar/hero manual - scroll-spy navigation, numbered section kickers,
  callouts, styled tables, dark code blocks, IBM Plex from a CDN with a
  system-font fallback. README.md -> README.html, X.md -> X.html; the plain-text
  (ASCII) companions and the verbatim LICENSE still come from md2html.py. Mermaid
  diagrams (the <!--MERMAID--> blocks) render from the CDN with an embedded-SVG
  fallback - pre-rendered into tools/mermaid-cache/ by tools/gen-mermaid-svg.py -
  so the pages also work offline / on AIX; the plain-text docs keep the ASCII
  diagram. The HTML is 7-bit-ASCII entity-encoded (VI-safe).

+ The top-level README is now the single documentation source, converted to
  Markdown (README.md): ALL-CAPS section headers became "##" sections (the
  in-body "IMPORTANT CHANGE ..." / "INSTALLATION (Windows)" notes became "###"
  sub-sections), and the DEVICE OPTIONS reference is now a consistent
  "Option | Description" table per module group. Its H1 is
  "# fetchconfig -- README / Documentation", so the generated page <title> is
  "fetchconfig -- README / Documentation" (fetchconfig-web reads the
  <title> to build its Help-menu entries). The hero carries the
  testers/compatibility notice as a
  red info box plus a pointer to the fetchconfig-web companion project. The old
  hand-maintained fetchconfig-documentation.html was retired in favour of
  README.html (generated from README.md), which added the pager_cmd option the old
  page was missing. (A styled fetchconfig-documentation manual was later
  reintroduced as a generated .md and is the current reference.)

+ contrib/windows/: Python ports of the two developer tools -
  record_session.py and generate_template.py - with the same command line
  and the same .hex/.txt formats as the Perl versions. build.cmd packages
  them into standalone record_session.exe and generate_template.exe with
  PyInstaller, so Windows users need no Perl, PuTTY or OpenSSH; the .py
  files also run on POSIX (paramiko for ssh). The notes are kept in
  contrib/windows/README.windows.md, from which "make doc" derives the
  README.windows text and .html like every other document.

+ Licensing is now sourced from a single file, LICENSE.md: an H1 title
  wrapping the verbatim GNU GPL version 2 in a fenced block. "make doc"
  derives LICENSE (plain text) and LICENSE.html from it, and copies LICENSE
  to COPYING. The license text is preserved byte-for-byte: md2html.py now
  renders a document that is just a title plus one fenced block as a
  verbatim pass-through (no heading, no indentation, no transliteration), so
  LICENSE and COPYING are identical to the canonical FSF GPLv2 text; the
  .html keeps the text verbatim inside a <pre>. The license is pure 7-bit
  ASCII (the five form-feed page breaks are the FSF original's).

+ New LICENSE-ADDITIONS.md (with derived LICENSE-ADDITIONS text and .html): a
  supplemental warranty and liability disclaimer for recipients in Germany
  and the EU. It does not alter or restrict the GPL (it adds no term within
  the meaning of GPL section 6); it clarifies how the GPLv2 warranty and
  liability disclaimers (sections 11 and 12) apply under mandatory German/EU
  law - excluding liability to the maximum extent permitted, keeping the
  mandatory carve-outs (intent, gross negligence, injury to life/body/health,
  Produkthaftungsgesetz, fraudulent concealment, Kardinalpflichten) and the
  section 521 BGB limitation for gratuitous provision - with severability and
  German governing law (CISG excluded).

+ t/42-directory-allowlist.t now skips gracefully (plan skip_all) when
  model::Detector cannot be loaded because the transport CPAN modules
  (Net::Telnet, ...) are absent, matching the guard already used in
  t/45/46/51. Previously it used require_ok and reported a hard failure on a
  minimal host without the transports; the directory-allowlist logic it tests
  needs no transport.

## 9.70

+ The e-mail's text/plain part now carries a plain-text summary - the
  statistics block and a per-device table (auto-sized columns, no diffs),
  matching the HTML data - so text-only clients and previews are useful,
  not just a "view in HTML" notice.

+ The HTML summary e-mail was restyled to match the fetchconfig-web mail:
  a grey canvas, a white rounded card with a dark-blue (#1f4e79) header bar
  carrying a small inline logo and "fetchconfig vX.Y", and the copyright
  footer placed below/outside the card. The logo is embedded in the mail as
  multipart/related image (Content-ID <fcwlogo>) inside a multipart/related{
  multipart/alternative{ text/plain; text/html }; image } structure matching the
  fetchconfig-web mailer exactly - 12-byte random boundaries and folded
  multipart Content-Type headers. The embedded logo is the complete
  fetchconfig-web PNG (an earlier build shipped a truncated copy with no
  IDAT/IEND, which mail clients could not render). The summary card is 820px
  wide so the full-report link fits on one line on desktop. The full-report link
  is now a styled button with a "copy this link" text fallback, and the
  plain-text part carries the report URL too. The embedded mail logo is
  independent of the report_logo= used in the on-disk HTML report, which is
  unchanged.

+ web_report_url is now the BASE URL of fetchconfig-web (the CGI itself,
  no query string, e.g. https://host/cgi-bin/fetchconfig-web.cgi).
  fetchconfig appends "?action=view_report&file=<report>" automatically so
  the e-mail's "full report" link points at the specific report that was
  written, not at the overview. Any query string already on the configured
  value is ignored, so an existing "?action=report" setting keeps working.

+ Documentation and source-comment consistency pass (README, HTML manual,
  and in-source comments brought into line with the 9.69 code - the -D/-T
  option descriptions, the same-second backup note now that writes use
  O_EXCL, and the system-directory/allowlist wording).

## 9.69

+ Device locking (lock=on, default off): before backing up a device,
  fetchconfig takes an exclusive flock on a per-device lock file so two
  runs cannot back up the same device at once (overlapping cron, or a
  "Backup Now" over a cron run). On contention it retries lock_retry times
  (default 5) at lock_retry_time-second intervals (default 10), then
  records the device as "skipped" - the existing per-device backup state -
  and continues; the process exit code is NOT changed by a lock-skip. The
  lock is released automatically when the run ends (even on crash) and the
  lock file is never unlinked. Options (per-device and default:):
  lock=on|off, lock_dir=$TAG|/path, lock_retry=N (>=0; 0 = skip on first
  contention), lock_retry_time=N (>=1 seconds). The lock directory is
  lock_dir=, else "<dir of fetchconfig.pl>/.lock", created 0700 if absent;
  if it cannot be created or used, fetchconfig exits 10 after the run.
  The lock key is sha256(dev_id). A new "directory: lock $TAG /path"
  allowlist type restricts lock_dir= when an allowlist is in use. Lock
  files are opened O_NOFOLLOW and created 0600. Use a LOCAL filesystem -
  flock over NFS (AIX) is unreliable.

+ A lock-skipped device is now reported as "skipped" in the e-mail
  summary (its own statistics row and State column) instead of "failed",
  and its per-device status file is written correctly - the skip path now
  records the repository and timing like the normal paths did. This also
  covers the system-directory and allowlist skips.

+ New --clean-lock-dir [N]: remove lock files older than N days (default
  30, minimum 1) from the lock directory, then exit. A lock file is only
  removed if it is not currently held (flock is tried first), so an in-use
  lock is never deleted. With -T it is a dry run: it shows what would be
  removed without removing anything.

+ A backup is written with O_EXCL: if a backup with the exact same name
  already exists - two runs completing within the same one-second
  filename resolution - fetchconfig refuses rather than silently
  truncating the earlier run's completed file and then comparing it with
  itself. (Device locking, lock=on, prevents the collision entirely; this
  is the safety net for runs that do not use it.)

+ keep= is validated when the device table is loaded: a value that is not
  a positive integer (a typo, or an inherited default:) is rejected with a
  clear error instead of being coerced to 0 and deleting every backup for
  the device on the next run.

+ timeout, fetch_timeout, banner_timeout and prompt_settle_ms are
  validated: a non-positive-integer value is ignored (with a warning) so
  the documented default applies, rather than coercing to 0 - where
  Net::Telnet's Timeout => 0 would block forever.

+ Fix a permission regression from 9.68: backup files and their directories
  were being forced to owner-only (0600/0700), which broke an unprivileged
  reader - fetchconfig-web runs fetchconfig as "nobody" for -l (list), -g
  (read content) and -g -m (diff), and could no longer traverse the
  directories or read the files. Repository permissions again follow the
  process umask, as before 9.68 (a setgid repository root still propagates,
  e.g. drwxr-sr-x). Only the parallel-fetch worker scratch files, which
  live in a private temp dir and are never read that way, stay owner-only.
  Restrict the repository directory yourself if the host is shared.

## 9.68

+ on_fetch_run is run without a shell: the value is split into a program
  plus literal arguments (quoting honoured) and executed directly, so
  shell syntax like ";", "|" or "$(...)" is passed as plain text, not
  interpreted. A start failure, signal or non-zero exit is logged. To run
  a pipeline, put it in a script and name the script.

+ repository=, template_dir= and the on_fetch_run program may not be a
  system directory (/bin, /sbin, /lib*, /usr/bin, /usr/sbin, /usr/lib*,
  /usr/share, /usr/include, /etc, /boot, /dev, /proc, /sys, /run,
  /var/run, /var/lock, the root "/", or anything under them). A device
  value is rejected and the device skipped; a directory: allowlist line
  that declares one is rejected at parse time.

+ A directory: allowlist that fails to parse (a bad or system-directory
  path, a duplicate or malformed tag) now aborts the run before any fetch
  or lookup, instead of continuing with a silently reduced allowlist.
  Each error is logged as before; the run exits non-zero.
  --list-allowed-dirs is exempt, so it can still report the errors.

+ Without a directory: allowlist, each distinct non-system repository=,
  template_dir= and on_fetch_run directory in use is reported once per run
  as a warning, so unrestricted paths are visible. (A system directory is
  always rejected, as above - it never reaches this warning.) The
  allowlist stays optional.

+ mask_secrets() masks by key prefix: password=, passphrase=, secret=,
  key= and token= are masked as well as pass=, enable= and community=,
  and a quoted value (commas/spaces included) is masked whole.

+ Parallel-fetch (-P) worker scratch files (in the private temp dir) are
  created owner-only. Repository backup files and directories continue to
  follow the process umask - an unprivileged reader such as fetchconfig-web
  (running as "nobody" for -l/-g) must be able to read them, so a hardcoded
  owner-only mode is wrong here; restrict the repository directory yourself
  if the host is shared.

+ comware-ssh, hirschmann, procurve and procurve-ssh now quote the learned
  prompt with regexp_quote_keep_bytes() like the other models, so a
  non-ASCII hostname cannot produce a prompt that never matches.

+ Templates may declare the syntax of the config they produce with a
  "# syntax_style: <token>" header comment (e.g. "# syntax_style:
  cisco-ios"). It is a plain comment - the template parser and the backup
  path ignore it entirely, so it is optional and backward-compatible and
  cannot change how a device is backed up. It is metadata for a config
  viewer (e.g. fetchconfig-web) to pick a syntax highlighter for a
  generic-model backup, whose "generic" model name otherwise says nothing
  about the output syntax. New option --template-syntax PATH reads one
  template and prints its declared style to stdout (exit 0), or nothing
  (exit 1) if undeclared, or an error (exit 2) if the file is unreadable;
  log output stays on stderr so stdout carries only the value. The value
  is a free-text token [A-Za-z0-9_-]+. The shipped cisco-ios.tmpl and
  procurve.tmpl now declare their style as examples.


+ -z and -Z gained -D and -T, mirroring -o/-e: with -D the zero-byte
  backups found are deleted (each by one plain unlink on its exact path -
  only the files, not directories; run -e -D afterwards to prune any
  emptied day/month dirs), and -T previews them ("would delete: unlink
  ..."). Without -D the behaviour is unchanged (list only). The exit
  status is still that of the check (1 if any zero-byte backups were
  found, 0 otherwise), whether or not they were deleted. -D now accepts
  -o, -e, -z or -Z; -T still requires -D.

## 9.66


+ cisco-asa-ssh and cisco-asa: a rejected enable password no longer hangs
  the fetch for the whole fetch_timeout. The ASA re-prompts "Password: "
  when the enable secret is wrong; the models now detect that second
  prompt and fail immediately with "enable failed: the device rejected
  the enable password ..." (the message points at a likely cause - a
  missing device-specific enable= falling back to a default: enable= that
  does not apply). The successful path (enable accepted, "#" prompt) is
  unchanged.


+ Change report: the Devices sidebar is hidden when the report is printed
  (an @media print rule), so the printed page uses the full width.

+ New documented device option "site=": a free-text site/location tag, like
  comment= (fetchconfig itself does not use it). It is intended for the
  fetchconfig-web application, which uses it for per-site access control -
  users see and edit only the devices whose site matches a site assigned in
  their user record; a device with no site= is visible only to "all sites"
  (site 0) users. Values should be single-byte characters. (The device-table
  parser already accepted arbitrary key=value options, so no parser change
  was needed - this documents site= as an official option.)

## 9.65

+ Change report: the "Changes" count per device now counts diff hunks (the
  number of places that differ) instead of old+new diff lines, which
  double-counted each changed line (e.g. 2 changed lines showed as 4).

+ Report masking: added the Hirschmann "users passwd <user> :vN:<hash>:"
  form - the username is kept and only the hash is masked (the generic
  passwd rule no longer masks the username on these lines). The :vN:<hash>:
  token is masked wherever it appears.

+ Report masking: added built-in masking for "wpa-passphrase <value>" and a
  bare "key <hex>". New email: report_hide=<regex> option (one per line,
  accumulating) masks the matched substring with **** for secrets the
  built-ins do not cover; invalid patterns are logged and skipped. All
  masking (built-in and custom) is governed by the mask_secrets master.
  The report_hide value is taken verbatim (the whole rest of the line), so a
  regex may contain commas (e.g. {m,n}), = and spaces with no quoting.

+ A first-ever backup is now reported as "initial" (not "changed") in the
  e-mail summary (its own statistics row and the device row) and in the
  change report. A first backup has no previous config to compare against,
  so marking it "changed" was misleading; "initial" is detected from the
  absence of a previous backup at save time.

+ Change report: a new device (one backup, no previous config) is now
  detected from the backup count and reported as "New" without attempting a
  diff - this removes the spurious, duplicated "requested backup 2 but only
  1 available" error lines a first-ever backup produced.

+ Change reports. After a run fetchconfig can write an HTML change report (a
  summary table plus a coloured diff per changed device) to an allowlisted
  "report" directory, and embed up to email_max_diff device diffs in the summary
  e-mail (email_max_diff defaults to 0 - no diffs unless set) with a link to the
  full report. New "directory: report" and "directory: report none" allowlist
  entries (the allowlist, when present, now covers four types). New email:
  options report_dir, write_report, email_max_diff, web_report_url, report_logo
  (embedded, 250x50), report_days
  (prune, exact-name unlink) and mask_secrets. Secret masking is best effort
  (common forms, after diffing, both sides) - reports remain sensitive. Each
  report diff is an "armored" <div data-device=...> for fetchconfig-web. No
  new libraries (MIME::Base64 is core). report_dir should be group-owned by
  the web server group with the setgid bit (g+s) so reports inherit the group
  for fetchconfig-web; fetchconfig does not change ownership itself.

+ procurve.tmpl: dropped the trailing space in the /Username:/ and
  /Password:/ expects - on a VT100/telnet device the space can arrive in a
  separate read, causing an intermittent login timeout. Validated over
  telnet on R.11 (menu) and K.15 (direct-to-CLI) firmware.

+ SECURITY FIX: the directory: allowlist was bypassed when repository=,
  template_dir= or on_fetch_run= was set only on a default: line - the
  check read the device line only. Enforcement now validates the effective
  value (default + device) via a new dev_option_raw accessor.

+ Template grammar: every state is now declared with the "state" keyword,
  including the per-transport entry states (e.g. "state state_login_ssh"),
  so a state header is always recognizable. An explicit "-> stay" transition
  is accepted (a plain expect with no arrow still defaults to stay). The two
  shipped templates and generate_template.pl were updated accordingly.

  INCOMPATIBLE grammar change - a template written for 9.64 or earlier will
  no longer parse. To migrate, add the "state" keyword before each bare
  entry-state header:
      state_login_ssh        ->  state state_login_ssh
      state_password_ssh     ->  state state_password_ssh
      state_login_telnet     ->  state state_login_telnet
      state_password_telnet  ->  state state_password_telnet
  (goto targets and other states are unchanged.) Verify with
  "fetchconfig.pl --check-template PATH".

+ generate_template.pl no longer emits the removed
  first_config_line_starts_with directive (it emits capture_from), and uses
  the new state syntax.

+ Directory allowlist state is reset at each device-table load (safe for a
  future long-lived process).

+ Documentation: reorganised the HTML manual into a clearer flow (front
  matter, getting started, configuration, supported devices, features,
  reference), added a Key concepts intro and a Security cross-reference to
  the allowlist, and documented the template lexical conventions and the
  stay transition. Silenced two harmless "used only once" compile warnings.

## 9.64

+ directory: $TAG aliases are now expanded centrally in dev_option, so ALL
  commands that read repository=/template_dir=/on_fetch_run= (fetch, -g, -l,
  -z, -Z, -e, -o, -s, -S, -t, --list-allowed-dirs) resolve a $TAG to its
  real path - previously only fetch and -t did, so e.g. -l reported "no
  backups" when the table used repository=$REPO1. -t still shows the
  configured value (the $TAG) in its template_dir column.

+ Fix -t/--list-template: a generic device that inherits template_dir from
  the "default: generic" line was wrongly reported as a "device" entry
  (duplicating the default directory). It is now correctly counted under the
  default scope; only a device's OWN template_dir= makes a "device" entry.

+ Fix -t/--list-template with directory: $TAG aliases: a template_dir set to
  a $TAG (as fetchconfig-web writes it) is now expanded to scan the real
  directory instead of failing. The template_dir column shows the configured
  value (the $TAG or literal path) so a consumer can match the device table;
  full_path is always the real resolved path.

+ directory: allowlist extended with a third type, fetch_run, constraining
  on_fetch_run= to programs in allowed directories ($TAG expanded in place;
  "directory: fetch_run none" forbids on_fetch_run). A directory: section
  must now cover all three types (repository, template, fetch_run).

+ New optional directory: allowlist in the device table. When present, a
  device's repository= and template_dir= must name a listed directory (by
  $TAG or exact path, trailing slash ignored, paths checked for /../, /./ and
  illegal characters, typed repository/template); an off-list value is rejected
  at fetch time and the device skipped. Absent section = no enforcement. New
  --list-allowed-dirs prints AND lints the allowlist (exit 2 if an entry is
  malformed or its directory is missing). Intended to let a less-trusted editor
  (fetchconfig-web) change devices without widening the set of usable
  directories.

+ -t/--list-template output changed to one TAB-separated row per template:
  <id> <section> <full_path> <model> <template_dir>, where <section> is
  "default" (the default: scope's directory, or the program default) or
  "device" (a device-specific template_dir=), so a consumer can populate the
  defaults editor and the device editor from one cached query. Device
  directories are deduplicated by configured path; a model may appear under
  both sections. Every directory to be scanned must exist - a missing
  configured path now exits 2.

+ Fix -t/--list-template: template directories are now deduplicated by their
  real (symlink-resolved) path, so the same physical templates directory
  reached through different paths (e.g. an install-dir version symlink) is
  scanned and listed once, not twice. Configured template_dir= paths are
  listed before the default templates/ fallback.

+ README/HTML/device_table.example: clarified that the generic model's
  model= (template selection) may be set on a "default: generic" line and is
  inherited by all generic devices, with per-device override.

+ README: renamed the "OPTIONS" section to "DEVICE OPTIONS" and restored the
  blank line before "PROCURVE SNMP BACKUPS".

+ README/HTML: the generic model is now the first entry in the per-model
  options list (README OPTIONS section) and the first row of the HTML
  per-model option matrix (was missing from the matrix, and listed last in
  the README).

+ README/HTML: the command-line options are now grouped by purpose
  (retrieval, housekeeping, template, fetching, output, generic) instead of
  one flat list under "retrieving a config"; -t/--list-template and
  --check-template are included in the reference. No behaviour change.

+ -v / --version now prints just the program version to stdout and exits 0
  (previously -v exited after the startup banner without a clean version
  line).

+ New -t / --list-template option: list the templates found in the default
  templates/ directory (always scanned) and in every template_dir= a loaded
  device configures, numbered, unique names; exit 0 if any found, 1 if none.
  It reads template_dir from the generic model's "default: generic
  template_dir=..." line as well as from individual devices, and logs each
  scanned directory as "N. template dir: <path>".

+ Makefile.PL: new "make doc" target regenerates the .md-derived docs
  (README.*, How-To-add-a-model) via tools/md2html.py.

+ New --check-template PATH option: structurally validate a generic-model
  template (grammar plus the load-time validator) without a device, and
  exit 0 (ok), 1 (errors) or 2 (file problem). PATH is the full path to the
  .tmpl file (a bare name is not resolved, as the same name can exist in
  different template_dir directories). It is a structural check only; it
  does not verify the template against a real device.

+ make test now validates every shipped templates/*.tmpl
  (t/41-shipped-templates.t), so a structurally broken template cannot be
  released.

+ Orphaned-backup cleanup (-o) now also finds a removed device's
  <dev_id>.status and <dev_id>.debug files at the repository root, not only
  its dated backup directories. They are listed by -o and, with -D, deleted
  with the orphaned backups (exact-name match, each file individually). This
  clears a decommissioned device's debug log, which can contain credentials.

+ Documentation: clarified in the generic-model and template-engine notes
  that the SAVED CONFIG itself contains credentials (encrypted or not),
  independent of the debug-log password masking, so a backup is sensitive
  even though the debug log masks the passwords sent during login.

+ Documentation: reworded the SECURITY NOTES in README and the HTML manual
  to note that config secrets are not always hashed - SNMP communities and
  some routing/VPN keys are cleartext, and Cisco type-7 passwords are
  reversible - rather than implying everything is a one-way hash.


## 9.63

+ The main README and fetchconfig-documentation.html now include a short
  overview of the template-driven generic model, pointing to
  README.generic-model, README.template_engine and README.record-session
  (the HTML links to the .html versions).

+ Added a template-driven "generic" model: a device can be backed up from
  a template file (templates/<name>.tmpl) instead of a hand-written Perl
  module. The template describes the login, enable, show and logout
  interaction as a small state machine - expect/send steps with the
  transport, prompt, timeouts, interrupt screens and ignore-lines as data
  - and the model fetchconfig/model/GenericTemplate.pm interprets it,
  reusing the shared SSH transport, prompt handling and escape stripping.
  A device selects it with model=<name>; transport is ssh or telnet. Per-
  transport entry states (state_login_ssh, state_login_telnet and their
  password states) let one template serve both transports. Verified
  against Cisco IOS-XE over telnet and SSH. The engine is new; verify a
  template against the target device before relying on it in production.

+ Added templates for two device families: cisco-ios.tmpl (clean CLI,
  telnet and SSH) and procurve.tmpl (HP ProCurve menu/VT100 firmware,
  using escape stripping, interrupt screens and menu navigation).

+ Added tools/generate_template.pl, which scaffolds a template from a
  session captured with record-session.pl. It infers the transport,
  prompt, show command and capture boundaries and marks the remaining
  judgement calls; the output is a draft to review and test.

+ Added template directives to trim the saved configuration: capture_from
  starts the file at the first line matching a regex, and skip_first drops
  a fixed number of leading lines, so the echoed command and the
  "Building configuration..." preamble are removed and the file starts at
  the real configuration, as a direct TFTP backup would. The number of
  lines dropped and the number saved are logged.

+ Added the send_match template action, which selects a menu item by its
  shown number (the captured group of an expect regex) rather than a
  hard-coded key, so a device that renumbers its menu still works.

+ Fixed clear-text passwords in the telnet session debug log: passwords
  are now sent through a shared helper (print_secret) that suspends
  dump_log around the write, so debug=on no longer records them. This
  applies to every telnet-capable model, not only the generic one.

+ Documentation (README.template_engine, README.generic-model,
  README.record-session) is now written in Markdown, with the plain-text
  and HTML versions generated by tools/md2html.py; "md2html.py --all DIR"
  converts a whole tree.

## 9.62

+ Replaced the hand-rolled command-line parser with Getopt::Long. The
  single-dash option syntax is unchanged, and "-g=value" is now accepted
  alongside "-g value".

+ Added tools/record-session.pl, a standalone helper that records a telnet
  or SSH session with a device as a byte-accurate hex dump and a readable,
  VT100-emulated transcript, for developing models and gathering test
  fixtures. Known secrets and password-prompt input are masked; see
  README.record-session.

+ Added the DEPENDENCIES file, documenting which Perl modules are core and
  which come from CPAN, per feature, for the supported Perl versions.

+ Added a LICENSE file (GPL-2.0-or-later, matching COPYING) and a
  .gitignore.

+ Fixed the HTML manual's sidebar navigation to follow the document's
  reading order.

## 9.61

+ Moved the repository maintenance and lookup modes (-g, -l, -z, -Z, -o,
  -e, -s, -S) out of fetchconfig.pl into a new module, fetchconfig/Tools.pm.
  Behaviour is unchanged - every mode keeps its arguments and exit codes -
  and fetchconfig.pl drops from about 1700 to under 600 lines.

+ Added a test suite under t/, run with "prove -I. t/" or "make test":
  pure-function tests (escape stripping, prompt quoting, backup-filename
  and timezone parsing, option handling) and filesystem tests against
  temporary repositories (backup writing, latest-backup selection,
  change comparison, directory maintenance). 178 assertions across eight
  files; only core Perl is required.

+ Added Makefile.PL. "make test" runs the suite; "make" and "make install"
  are placeholders (fetchconfig is installed by hand, see the README).

## 9.60

+ Added the mediant-sbc model for AudioCodes Mediant SBCs and gateways
  with the current Cisco-style CLI, over SSH (default) or telnet. It
  drives the device's pager, enters enable mode, and reads the
  configuration; an automatic transport fallback never downgrades a
  credential from SSH to cleartext on an authentication failure.

+ Added shared wait_for_command_prompt() handling for full-screen and
  menu-driven CLIs, with a per-model hook for the banners and menus a
  device interposes before its prompt; ProCurve now uses it.

+ Added a "How to add a model" manual (Markdown and HTML) and a small,
  dependency-free generator (tools/md2html.py) that produces the HTML
  from the Markdown.

## 9.59

+ Added a shared SSH transport (ssh_open) used by all SSH models, with a
  per-model hook for the legacy key-exchange and cipher settings older
  switches require. Removed the duplicated connection code from the
  individual models.

+ Fixed the debug trace for SSH models so that debug=on records the SSH
  client's own diagnostics followed by the session, in a 0600 file.

## 9.58

+ Added shared expect_enable_prompt() handling with per-model hooks
  (prompt prefix and suffix) for device-specific prompts, and migrated
  the models to it, removing their private copies where no
  model-specific behaviour was needed. Login and enable-mode behaviour
  is unchanged.

+ Added shared ANSI/VT100 escape-sequence stripping and migrated the
  ProCurve models to it.

+ Added parallel device fetching (-P N): independent devices are fetched
  concurrently, with each device's output shown as one uninterrupted
  block in completion order. -P 1 (the default) is unchanged.

+ Fixed ProCurve cursor-control and hide-cursor escape handling, and
  stopped treating an empty configuration as valid data.

- Fixed a race between parallel workers (-P) and the repository scan.

## 9.57

+ Added the nexus-ssh model for Cisco Nexus (NX-OS) over SSH.

+ Made the per-device repository scan much faster by descending only
  into the relevant directory instead of walking the whole tree.

+ Completed the model list in the README.

## 9.56

  This entry summarises how the 9.x fork differs from upstream 0.25.
  Intermediate fork versions that were later superseded are not listed.

MODELS AND TRANSPORTS

+ Added SSH counterparts of the telnet models where the device allows it
  (Cisco IOS, Cisco ASA, Comware, ProCurve). These transports do not
  verify the SSH host key; the limitation is documented.

+ Added new models and transports: Comware (SSH), Hirschmann, Zyxel,
  PLANET (SSH), Aruba CX (SSH), TP-Link Easy Smart (web UI), ProCurve
  1700 (web UI), and ProCurve ProVision (SNMP + TFTP).

+ Improved prompt handling for devices that change their prompt between
  login, enable, configuration and command modes.

+ Added per-model handling of volatile configuration lines so that
  values expected to change between fetches do not create spurious
  differences.

+ A failed fetch no longer replaces a good backup with an empty file.

BACKUP FILES AND COMPARISON

+ Preserved the trailing newline in saved configurations.
+ Parse backup timestamps and timezone tokens (numeric offset, AIX,
  Solaris and Windows forms) and order backups by parsed time rather
  than by filename.
+ Validated the filename suffix option (filename_append_suffix).
+ Gave operations a 30-second default timeout so they cannot wait
  indefinitely.

COMMAND-LINE OPTIONS

+ Added maintenance and lookup options for listing, retrieving,
  comparing and cleaning up stored configurations (-g, -m, -n, -l, -z,
  -Z, -s, -S, -o, -e, -D, -T), and -f to write results to a file.
+ Clearer errors for invalid option combinations and values.

E-MAIL

+ Added an e-mail summary of each run, with options for recipients,
  formatting and TLS, and without exposing passwords in diagnostics.

STATUS

+ Added a per-device status file recording the outcome of the last run,
  so a failed fetch does not leave misleading success information.

SECURITY

+ Validated device identifiers and other externally supplied values.
+ Masked passwords and community strings in logs and e-mail.
+ Created debug files with restrictive (0600) permissions.
+ Used safer filesystem calls (three-argument open, File::Path).
+ Documented the security limitations of each transport.

CORE

+ Reduced duplicated per-model code by moving common behaviour into
  shared helpers.
+ Improved error propagation so failures are reported rather than
  silently treated as success.
+ Preserved command-line and backup compatibility throughout.

DOCUMENTATION

+ Updated the README, model documentation, command-line help and
  configuration examples for the new models, transports and options.

## 0.25
+ CiscoSG300.pm: support for Cisco SG300.

## 0.24
+ Coriant8600.pm: support for Coriant 8600.
+ CiscoIOSXR.pm: support for Cisco IOS XR.
+ NECUnivergeIX.pm: support for NEC Univerge IX series.

## 0.23
+ support for -line=string switch for passing device table lines
  directly into the command-line.
+ option on_fetch_cat=1 issues current configuration to stdout.
+ Acme.pm: support for Oracle Acme Packet.
+ Mediant.pm: support for Audiocodes Mediant.

## 0.22
+ JunOS.pm: support for Juniper JunOS.

## 0.21
+ TellabsMSR.pm: support for Tellabs MSR Routers.

## 0.20
+ CiscoPIX.pm: support for Cisco PIX.

## 0.19
+ suport for Mikrotik RB800.

## 0.18
+ support for 3Com MSR devices.

## 0.17
+ bug #25475: Stuart Schneis added compatibility for Dell 6224P, 5324, 5424

## 0.16
+ rip@devco.net added CiscoASA.pm sr #106606: Cisco ASA Support 

## 0.15
+ support equal '=' character in values for options.

## 0.14
+ option timezone=hide omits timezone name from file name.
+ added DmSwitch.pm for Datacom DmSwitch devices.

## 0.13
+ resort to strftime -%Z for tz name in systems which
  lack support for strftime %z for tz offset (Solaris 7).
+ added FETCHCONFIG_DEV_ID and FETCHCONFIG_DEV_HOST
  environmental variables to external on_fetch_run program.

## 0.12
+ option on_fetch_run to call an external program whenever
  a config backup is fetched.
+ append timezone offset to backup filename.
+ Sergey Alexanov added Terayon.pm for Old Terayon 3200/3500 CMTS.

## 0.11
+ add retrieval timing info into log.

## 0.10
+ bug #21501: Problem if device-specific-options are not specified

## 0.9
+ Slightly better device table parser in order to support
  options with blank spaces. Example: show_cmd=show run

## 0.8
+ Julien Louis added Dell.pm for Dell PowerConnect switches.

## 0.7
+ added Riverstone.pm for Alcatel Ethernet Routers.

## 0.6
+ added Parks.pm.
+ log program version. (cmd line option: -v)

## 0.5
+ added show_cmd option for older routers in CiscoIOS.pm. (Task 6204)
+ added FortiGate.pm.  (Doug Schaapveld / Task 6205)
+ modified CiscoIOS.pm, FortiGate.pm to strip leading "show" commands
  and other info.  This results in clean configs that can be used
  as-is to restore a device.  (Doug Schaapveld)
+ added ProCurve.pm for HP Procurve switches.  (Doug Schaapveld)

## 0.4
+ added CiscoCAT.pm contributed by Marcos Sandez.

## 0.3
+ ported to Windows.

## 0.2
+ new filesystem layout.
+ FSF address updated.

## 0.1
+ notes about the device id.
+ copyright notice at beginning of source files.
+ added this CHANGES file.
