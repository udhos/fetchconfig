# fetchconfig -- Generic Model & Template Engine

This document covers the template-driven **generic model** for fetchconfig: what
it is and how to select it, the `record-session.pl` tool for capturing a device
session, and the full engineering reference -- architecture, template grammar,
execution semantics, and how to write, test and generate templates. It is written
both as a quick start and as the reference for a software engineer who will author
templates or work on the engine itself.

<!--nav-group: Overview-->

## Generic model -- overview

The "generic" model lets a device be backed up from a TEMPLATE file instead of a
hand-written Perl model. The template describes the login/enable/show/logout
interaction as a small state machine; the generic model interprets it. For a
clean-CLI device (Cisco IOS and similar) a template is a short data file rather
than ~200 lines of Perl, and a family of similar devices can share or clone one.

Historically each device family in fetchconfig is a Perl module under
`fetchconfig/model/` (about 150-300 lines) implementing a fixed interaction: log
in, enter enable mode, disable the pager, send a show command, capture the output,
log out. The models differ mostly in *data* -- prompt strings, the show command,
which lines are volatile -- not in *logic*. The generic model factors that
interaction out as data: a device is described by a template
(`templates/<name>.tmpl`) and the model `fetchconfig::model::GenericTemplate`
interprets it.

> [!note] Status
> The template parser/validator is production-ready and unit tested
> (`t/40-template-parser.t`). The execution engine has been verified against a real
> Cisco IOS-XE over both telnet and SSH, and against an HP ProCurve menu/VT100
> switch. Menu/VT100 devices are supported by the format (`strip_ansi`, interrupt
> screens, multi-expect branches) but each needs its own template and real-device
> testing. The engine is not a full terminal emulator and does not aim to replace
> every hand-written model; a device whose behaviour the state machine cannot
> express still needs Perl (see [Limitations](#limitations)).

The rest of this document is the session-capture tool, then the full reference:
[selecting the model](#selecting-the-generic-model), the [template grammar](#template-grammar),
[execution semantics](#execution-semantics), the per-model [state machines](#model-state-machines),
and [writing](#writing-a-template) / [generating](#generating-a-template) templates.

## Selecting the generic model

In the device table:

```
generic  <dev_id>  <host>  model=<name>,transport=ssh|telnet,<options>
```

- `model=<name>` is **mandatory**; it loads `templates/<name>.tmpl`.
- `transport` is `ssh` or `telnet` (there is no `auto` yet). If omitted, the
  template's first-listed transport is used.
- A device-table option **overrides** the same-named template value. This is the
  standard two-layer resolution (`Abstract::dev_option`): the template is the
  model default, the device line is the per-device override (e.g.
  `banner_timeout=60` on the device line beats the template's).

All standard options apply: `user`, `pass`, `enable`, `repository`, `timeout`,
`keep`, `changes_only`, `on_fetch_run`, `on_fetch_cat`, `timezone`,
`filename_append_suffix`, `comment`, `debug`.

See `templates/cisco-ios.tmpl` (telnet + SSH, clean CLI) and
`templates/procurve.tmpl` (menu/VT100) for worked examples.

<!--nav-group: Capture tool-->

## Session capture tool (record-session.pl)

`tools/record-session.pl` is a standalone helper for capturing a telnet or SSH
session with a network device as a byte-accurate log. Use it when writing a new
fetchconfig model or template, and to gather fixtures for the test suite: it
records exactly what a device sends and what you type, so you can see the prompts,
escape sequences and command output a model has to handle.

It connects the way a model does -- `Net::Telnet` for telnet, `Net::OpenSSH`
wrapped in `Net::Telnet` for SSH -- then hands you a live interactive session and
writes two files.

### Output files

- **`<base>.hex`** -- an offset + hex + ASCII dump of the EXACT bytes, both
  directions, in the PuTTY "all session output" style. This is the authoritative
  record you build a model from. Direction is marked `<` (device -> you) and `>`
  (you -> device).
- **`<base>.txt`** -- a human-readable render. Device output is replayed through a
  small ANSI/VT100 screen emulator, so a menu-driven, cursor-addressed device
  (e.g. HP ProCurve) is shown as the SCREENS you saw -- not as an unreadable stream
  of escape codes. A screen snapshot is written when the device clears the screen
  AND before each command you type, so every prompt state is captured (e.g.
  ProCurve privileged `#` -> operator `>` -> logout `[y/n]?`). A line-oriented
  device (Cisco IOS) renders as a normal scrolling transcript. Typed input appears
  as `> ...` lines.

The `.hex` is the truth; the `.txt` is a readability aid, and its header says so.

### Usage

```
record-session.pl -h HOST [-t ssh|telnet] [-u USER] [-p PASS]
                  [-o BASE] [-m SECRET]... [--no-auto-secrets]
                  [--timeout N]
```

```railroad
cli-record-session
`-h HOST` is required. The transport fork shows that `-u` / `-p` apply to ssh only; `-p` prompts when its value is omitted.
```

- `-h, --host HOST` -- device hostname or IP (HOST:PORT allowed)
- `-t, --transport T` -- ssh (default) or telnet
- `-u, --user USER` -- SSH login username (SSH only; telnet logs in live at the
  device prompts)
- `-p, --password PASS` -- SSH login password (SSH only; prompted, no echo, if `-p`
  is given with no value)
- `-o, --output BASE` -- output basename -> `BASE.txt` and `BASE.hex` (default:
  `session-<host>-<timestamp>`)
- `-m, --mask SECRET` -- an exact string to mask, repeatable; matched literally so
  a value may contain commas or semicolons. Use for SNMP communities, the enable
  password, and any other known secret.
- `--no-auto-secrets` -- do not apply the built-in output patterns
- `--timeout N` -- per-read timeout in seconds (default 30)
- `--help` -- show help
- `-V, --version` -- print version and copyright, then exit

End the session with the device's own `exit`/`logout` or with `Ctrl-]` (as in
`telnet(1)`). Enter the enable password at the device's own prompt during the
session.

Examples:

```
# SSH, credentials on the command line, mask two known secrets:
record-session.pl -h sw1.example.com -t ssh -u manager \
                  -m public -m myEnablePass -o sw1-ssh

# Telnet, log in interactively:
record-session.pl -h sw1.example.com -t telnet -o sw1-telnet
```

### Masking

All masking is SAME-LENGTH: a secret of N bytes becomes N mask characters, so byte
offsets and line lengths are preserved and the `.hex` stays a faithful fixture.

Masked automatically:

- the SSH `-u`/`-p` values (the tool knows them);
- every `-m` string, on an exact byte match in either direction;
- a best-effort set of patterns for secrets the DEVICE prints (Cisco
  "password 7 ...", "secret 5 ...", "snmp-server community X", keys);
- the input typed after a "Password:"-style prompt. Because a telnet login/enable
  password is typed live and often echoed by the device, the tool watches for a
  prompt ending in `Password:` / `password#` / `Password>` etc. and masks
  everything -- input and echo -- until you press Enter.

Masking is finalized at the END of the session on COMPLETE lines, so a secret, a
`-m` token or a typed password split across two network reads is still masked as a
whole; because every mask is same-length, the `.hex` keeps the original per-read
framing.

Masking of what the DEVICE prints, and the password-prompt heuristic, are BEST
EFFORT and can miss things (an unusual prompt, a hash format not in the pattern
set). ALWAYS review both files before sharing them or committing them as fixtures.
The tool prints this reminder when it finishes.

### Notes

- Over SSH the pty is sized to your local terminal (from `stty size`, else 80x40)
  so a full-screen device draws within your terminal during the live session
  instead of overflowing it. A 40-row device such as the ProCurve 8212zl then
  renders live the way PuTTY shows it.
- Over telnet the tool answers the device's option negotiation (accepts the
  device's ECHO and SGA, offers TTYPE and NAWS) so the session behaves like a real
  client. The raw IAC (`0xff`) bytes are still recorded in the `.hex` so
  `generate_template.pl` can detect a telnet capture, but they are kept out of the
  live view and the `.txt` render.
- Perl module requirements. Everything the tool uses is part of the Perl core
  (`Getopt::Long`, `IO::Handle`, `POSIX`, `IO::Select`) EXCEPT the transport
  modules, which come from CPAN:
  - `Net::Telnet` -- required for BOTH transports (telnet directly, and SSH is
    wrapped in `Net::Telnet`). Always needed.
  - `Net::OpenSSH` -- required for `-t ssh` only; also needs the `ssh` client binary
    in PATH.
  - `IO::Pty` -- pulled in by `Net::OpenSSH` (pseudo-terminal); needed for `-t ssh`.

  Install, e.g.: `cpan install Net::Telnet Net::OpenSSH` (`IO::Pty` comes in as a
  `Net::OpenSSH` prerequisite). A telnet-only user needs only `Net::Telnet`. None
  of these is core in any Perl release, including 5.40; see the top-level
  DEPENDENCIES file.
- The live terminal shows the device's raw output (so you can navigate menus); the
  readable, emulated view is in the `.txt`.

<!--nav-group: Reference-->

## Architecture

Three pieces:

- **`GenericTemplateParser`** -- pure function: parse template text into a
  structure, validate it, return `{ directives, states, interrupts, ignores,
  errors }`. No I/O, no device. Fully unit-tested (`t/40-template-parser.t`).
- **`GenericTemplate`** (the engine) -- a `fetchconfig::model::Abstract` subclass
  registered as the model `generic`. It loads the template for a device, opens the
  transport (reusing `Abstract::ssh_open` for SSH), runs the state machine,
  captures the config, trims it, and hands it to `Abstract::dump_config`. The
  fetch pipeline (compare, discard-if-unchanged, expire, record) is inherited
  unchanged.
- **`tools/generate_template.pl`** -- scaffolds a template *draft* from a session
  captured with `tools/record-session.pl` (see [Generating a template](#generating-a-template)).

The engine reuses the shared machinery in `Abstract`: `ssh_open`,
`wait_for_command_prompt`, `stripansi`, `regexp_quote_keep_bytes`, `print_secret`,
`dump_config`, `config_equal_ignoring_lines`. It adds only the template
interpreter.

## Template grammar

A template is line-oriented. `#` begins a comment **except** inside a `/regex/`, a
`"double-quoted"` or a `'single-quoted'` string. Blank lines are ignored.

Lexical conventions: `/regex/` is a regular expression (used in `expect`,
`ignore`, `interrupt`); `"text"` is a literal string to send; a directive value is
bare or single-quoted (e.g. `strip_ansi no`, `prompt_tail '#'`).

### Directives (top of file)

A template may also carry a syntax-style hint for config viewers:

    # syntax_style: cisco-ios

This is a plain `#` comment -- the parser and the backup path ignore it completely
(optional, cannot affect a backup). It names the syntax of the config the template
produces, so a viewer such as fetchconfig-web can pick a highlighter for a
`generic`-model backup (whose model name says nothing about the output syntax -- 
Cisco-like, JSON, XML, INI, plain text). Put it in the template's header comment
block. The value is a free-text token `[A-Za-z0-9_-]+`. fetchconfig-web currently
recognizes `cisco-ios`, `procurve`, `comware`, `zyxel`, `aruba-cx`, `nexus`,
`mediant`, `template`, `json`, `xml` and `generic`; the set is open, and any other
or absent value falls back to plain text. Read it via:

    fetchconfig.pl --template-syntax /path/to/template.tmpl

which prints the value to stdout (exit 0), nothing if undeclared (exit 1), or an
error to stderr if unreadable (exit 2).

All optional; defaults in parentheses.

| Directive | Meaning |
|---|---|
| `transport ssh telnet` | allowed transports, in preference order |
| `banner_timeout N` | seconds to wait for the first prompt (30) |
| `fetch_timeout N` | seconds to wait for the show output (base `timeout`) |
| `fetch_delay N` | seconds to pause after connect (0) |
| `max_visits N` | global cap on self-loops (8) |
| `strip_ansi yes\|no` | strip VT100/ANSI escapes from device output (no) |
| `prompt_head 'REGEX'` | matched before the learned hostname (empty) |
| `prompt_tail 'REGEX'` | matched after it (`#`) |
| `ssh_extra_opts 'STRING'` | extra ssh client options (legacy crypto) |
| `prompt_settle_ms N` | drain the channel to idle N ms before matching the prompt (0 = off; for SSH CLIs whose banner races the prompt) |
| `type_delay_ms N` | type each send char-by-char, N ms apart (0 = off; for devices that drop fast/pasted input) |
| `show_cmd 'CMD'` | config command for `send show_cmd`; device option `show_cmd` overrides it (`wrterm` -> `write term`) |

`prompt_settle_ms` and `type_delay_ms` (added in 9.74) are also accepted as
device-table options -- the device line overrides the template. Both default to 0
(off), so a template that does not set them behaves exactly as before. They
reproduce, in the generic engine, the SSH per-step settle and char-by-char typing
that the hand-written SSH models (Aruba-CX, Nexus, PLANET) provide.

*History:* the no-op `prompt_settle` directive was removed in 9.72; the
`prompt_settle_ms` directive above is the real, implemented control and is
distinct from it.

### Trimming the saved config

The capture is the text between the show-command send and the next prompt; it
begins with the device echoing the command and any preamble ("Building
configuration...", "Running configuration:"). Trim it with one of:

| Directive | Meaning |
|---|---|
| `capture_from /regex/` | start the config at the first matching line |
| `skip_first N` | drop the first N captured lines |

If both are given, `skip_first` is applied first, then `capture_from`. The engine
logs `dropped N leading noise line(s)...` and `fetched: N lines` (the count
actually saved).

Example (Cisco, matches a TFTP export):

```
capture_from  /^!/
```

### Global lists

Checked/applied regardless of state:

- `interrupt /REGEX/ -> ACTION` -- a screen that may appear at any prompt wait (a
  menu, "Press any key", a "[y/n]?" confirmation). Handled by
  `wait_for_command_prompt`.
- `ignore /REGEX/` -- a line the device rewrites on its own every read (a
  timestamp). It is removed from **both** files before a `changes_only`
  comparison, so it does not cause a spurious backup. Do **not** ignore a line
  that reflects a real change (e.g. a firmware-version header that changes only on
  upgrade).
- `canon /PATTERN/REPLACEMENT/` -- like `ignore`, but rewrites only PART of a line
  (`s/PATTERN/REPLACEMENT/g` on both files before the `changes_only` comparison)
  instead of dropping the whole line. Use it where a device re-serialises part of
  a line on every read but the rest still carries real signal -- e.g. a re-salted
  hash whose stable prefix must still be compared, so a plain `ignore` would also
  hide a genuine change. REPLACEMENT is **literal** (no `$1` -- use a
  look-behind/-ahead in PATTERN); rules accumulate and run before `ignore`; the
  saved file is never modified. Example (Hirschmann `:v1:` password, keeping the
  password-derived 18-hex prefix, collapsing the salt):
  `canon /(?<=:v1:[0-9a-fA-F]{18})[0-9a-fA-F]+(?=:)/<v1-salt>/`

### States

The engine starts at the reserved entry state for the chosen transport:

- `state state_login_ssh` / `state state_password_ssh`
- `state state_login_telnet` / `state state_password_telnet`

At least one of `state_login_ssh` / `state_login_telnet` must exist. SSH is already
authenticated when the session opens, so its entry state typically just matches the
prompt; telnet does interactive login. The two paths converge (via `goto`) on the
shared states.

Every state is declared with the `state` keyword, including the reserved entry
states above: `state <name> [max_visits N]`.

Inside a state:

```
expect PATTERN -> ACTION [-> goto STATE | -> done]
send "text" | send user|pass|enable|show_cmd [-> goto STATE | -> done]
send_secret pass|enable
send_nolf "text"
send_match
nop
capture_start
capture_stop
```

- `expect PATTERN` waits for `PATTERN` (a `/regex/` or the bareword `prompt`) then
  performs `ACTION`. **Multiple `expect`s in one state are tried in order, first
  match wins** -- order the most specific first.
- `PATTERN = prompt` is the learned prompt: `prompt_head` + the byte-quoted
  hostname + `prompt_tail`, tolerating trailing VT100 escapes. The hostname is
  learned the first time a `prompt` expect matches, using a generic `(\S+)`
  capture.
- A **standalone `send`** (no preceding `expect`) sends immediately without waiting
  for a prompt -- used after capture to send `exit` (the device is already at the
  prompt).
- `send_secret` sends a password, masked in the debug log (`print_secret`); under
  `type_delay_ms` it is typed char-by-char and still kept out of the log.
- `send show_cmd` sends the config command resolved from the `show_cmd` directive
  or the `show_cmd` device option (with the `wrterm` -> `write term` alias), so one
  template serves devices that need a different show command.
- `send_nolf` sends without a trailing newline (a pager space, a menu key).
- `send_match` sends the captured group `$1` from the state's matching `expect`
  regex, as a keystroke -- e.g. pick a menu item by its shown number:
  `expect /(\d+)\. Command Line \(CLI\)/ -> send_match`. This survives a menu that
  renumbers its items.
- `capture_start` / `capture_stop` bracket the config: the saved config is the text
  captured between the show-command send and the closing prompt.

A transition is `-> goto STATE`, `-> done`, or `-> stay` (re-enter the same state).
A plain `expect` with no arrow defaults to `stay`. A state that can re-enter itself
must be bounded by `max_visits`.

A `-> stay` loop repeats a state until something changes -- typically draining a
pager on a device that cannot disable it (the shipped templates disable the pager
with `term len 0` / `no page`, so they do not need it):

```
state drain_pager
    expect /--More--/  -> send_nolf " "  -> stay   # space per page, repeat
    expect prompt      -> nop             -> goto show
```

`max_visits` bounds the loop so a device stuck on `--More--` cannot loop forever.

A template must contain exactly one `capture_start` and one `capture_stop`.

### Validation

The parser rejects a template that could hang or misbehave, at load time:

- an unbounded self-loop (a state that can `goto` itself with no `max_visits`)
- a `goto` to an unknown state
- a missing or duplicated `capture_start` / `capture_stop`
- an unreachable state (from any transport entry state)
- no transport entry state
- a bad `transport` value

### Grammar (EBNF)

A formal summary of the syntax the parser accepts (`[]` optional, `{}`
repetition, `|` alternation). The grammar is line-oriented: the real unit is one
physical line, split on `\n`, trimmed of surrounding whitespace, with blank lines
ignored. A `state_line` attaches to the most recently declared `state`.

```ebnf
(* fetchconfig generic-model template grammar *)

template       = { line } ;
line           = global | state_header | state_line | comment_blank ;

(* Comments: "#" to end of line, EXCEPT inside /regex/, "..." or '...'. *)
comment_blank  = [ ws ] , [ "#" , { any } ] ;

(* ---- globals (matched anywhere; by convention at the top) ------------- *)
global         = transport | interrupt | ignore | canon | capture_from | scalar ;

transport      = "transport" , ws , tkind , { ws , tkind } ;
tkind          = "ssh" | "telnet" ;
interrupt      = "interrupt" , ws , regex , arrow , action ;   (* global, every state *)
ignore         = "ignore"    , ws , regex ;                    (* drop whole line in compare *)
canon          = "canon" , ws , "/" , pat , "/" , rep , "/" ;  (* pat,rep: no unescaped "/"; rep literal *)
capture_from   = "capture_from" , ws , regex ;
scalar         = scalar_key , ws , value ;
scalar_key     = "banner_timeout" | "fetch_timeout" | "fetch_delay" | "max_visits"
               | "strip_ansi" | "prompt_head" | "prompt_tail" | "ssh_extra_opts"
               | "skip_first" | "prompt_settle_ms" | "type_delay_ms" | "show_cmd" ;
value          = dqstring | sqstring | bareword_to_eol ;       (* surrounding quotes stripped *)

(* ---- states ---------------------------------------------------------- *)
state_header   = "state" , ws , state_name , [ ws , "max_visits" , ws , integer ] ;
state_line     = "capture_start" | "capture_stop" | expect | send_now ;

expect         = "expect" , ws , matcher , arrow , action , [ arrow , expect_next ] ;
matcher        = "prompt" | regex ;                            (* "prompt" = learned prompt *)
expect_next    = "goto" , ws , state_name | "done" | "stay" ;  (* default: stay *)

send_now       = ( "nop" | send_verb , ws , send_arg ) , [ arrow , send_next ] ;
send_next      = "goto" , ws , state_name | "done" ;           (* default: done *)

(* ---- actions (right side of an expect / interrupt arrow) -------------- *)
action         = "nop" | "capture_start" | "capture_stop" | "send_match"
               | send_verb , ws , send_arg ;
send_verb      = "send" | "send_nolf" | "send_secret" ;
send_arg       = dqstring | opt_name ;
opt_name       = "user" | "pass" | "enable" | "show_cmd" ;

(* ---- terminals ------------------------------------------------------- *)
arrow          = [ ws ] , "->" , [ ws ] ;
regex          = "/" , { "\\" , any | not_slash } , "/" ;
dqstring       = '"' , { any } , '"' ;
sqstring       = "'" , { any } , "'" ;
state_name     = non-ws , { non-ws } ;
integer        = digit , { digit } ;
ws             = ( " " | "\t" ) , { " " | "\t" } ;
```

The same productions as railroad (syntax) diagrams:

```text
template
  line* :
    global     : transport | interrupt | ignore | canon | capture_from | scalar
    state NAME [max_visits N]
      state_line* :
        expect  matcher -> action [-> next]
        send_now  verb  [-> next]
        capture_start | capture_stop
    comment / blank

  matcher : prompt | /regex/
  action  : send|send_nolf|send_secret ( "text" | user|pass|enable|show_cmd )
          | send_match | nop | capture_start | capture_stop
  next    : -> goto STATE | -> done | -> stay      (expect defaults to stay)
```
<!--MERMAID
railroad-ebnf-beta
    template = { line } ;
    line = global | state_header | state_line | comment ;
    global = transport | interrupt | ignore | canon | capture_from | scalar ;
    state_header = "state" , name , [ "max_visits" , integer ] ;
    state_line = "capture_start" | "capture_stop" | expect | send_now ;
    expect = "expect" , matcher , "->" , action , [ "->" , next ] ;
    send_now = ( "nop" | send_verb , send_arg ) , [ "->" , next ] ;
    matcher = "prompt" | regex ;
    action = "nop" | "capture_start" | "capture_stop" | "send_match" | send_verb , send_arg ;
    send_verb = "send" | "send_nolf" | "send_secret" ;
    send_arg = string | "user" | "pass" | "enable" | "show_cmd" ;
    next = "goto" , name | "done" | "stay" ;
MERMAID-->

Constraints the grammar alone cannot express, enforced by the loader
(see **Validation** above):

- **Exactly one** `capture_start` and **exactly one** `capture_stop` across the
  whole template -- whether written as a standalone line or as an `expect`/
  `interrupt` action.
- At least one of **`state_login_ssh`** / **`state_login_telnet`** must be
  defined: the per-transport entry states (also reserved: `state_password_ssh`,
  `state_password_telnet`). The engine starts at `state_login_<transport>` for
  the chosen transport.
- Duplicate `state` names are rejected; `*_ms` directives must be non-negative
  integers.
- Default transitions: an `expect` with no `-> ...` falls through to **`stay`**
  (re-enter the same state, bounded by `max_visits`); a `send_now` with no arrow
  ends the run (**`done`**).
- `send_match` and `capture_start` / `capture_stop` are valid only as an
  `expect` / `interrupt` *action* (and `capture_start` / `capture_stop` also as
  their own line) -- not as a `send_now` verb, which is one of `send` /
  `send_nolf` / `send_secret` / `nop`.

## Execution semantics

A template is a state machine: each `state` waits for the device (`expect`), runs
an action, and names the next state. Most templates follow the same arc -- a
per-transport entry state, login, `enable`, pager-off, the show command, capture,
and logout -- and omit the phases their device does not need (no enable, no pager, a
menu to escape, ...). The canonical arc:

```text
  transport ssh    -> state_login_ssh ----\
  transport telnet -> state_login_telnet -> [password] -> after_login
                                                               |
  at prompt: send "enable"  (state_login_ssh / after_login)    |
                            v                                   v
                          enable --[password]--> pager --\   enable
                          enable / pager --[at prompt] pager-off--> show
                          show    --[at prompt] show-command----> capture
                          capture (capture_start .. capture_stop)-> logout
                          logout  --(send exit, no wait)--------> done

  Any expect may instead match a global interrupt (send a keystroke and
  re-enter the state); self-loops are bounded by max_visits.
```
<!--MERMAID
stateDiagram-v2
    [*] --> state_login_ssh: transport ssh
    [*] --> state_login_telnet: transport telnet
    state_login_telnet --> password: Username, send user
    state_login_telnet --> after_login: Password, send pass
    password --> after_login: Password, send pass
    state_login_ssh --> enable: at prompt, send enable
    after_login --> enable: at prompt, send enable
    enable --> pager: enable password, send secret
    enable --> show: at prompt, disable pager
    pager --> show: at prompt, disable pager
    show --> capture: at prompt, send show command
    capture --> logout: at prompt, capture_stop
    logout --> [*]: send exit
MERMAID-->

State and transition names above are conventional, not reserved: only the entry
states `state_login_ssh` / `state_login_telnet` are special. Each shipped template
has its own state-machine diagram, listed under
[Model state machines](#model-state-machines) below.

For each state the engine:

1. Applies any `capture_start` in the state (turns capturing on).
2. If the state has a standalone `send`, performs it and transitions -- no wait.
3. Otherwise builds one combined `waitfor` from the state's `expect` patterns (in
   order) plus the global `interrupt` patterns, with the state's timeout
   (`banner_timeout`, or `fetch_timeout` while capturing).
4. On a match, classifies which pattern matched (first wins). An `interrupt` sends
   its keystroke and re-enters the state. A `prompt` learns the hostname on first
   match. The matched `expect`'s `ACTION` runs, then its transition.
5. While capturing, the text before each matched prompt (the `prematch`) is
   accumulated, ANSI-stripped if `strip_ansi yes`.
6. On `capture_stop`, capturing ends and `capture_done` is set.

A state that times out logs which patterns it was waiting for. Self-loops are
bounded by `max_visits`; there is also an absolute per-fetch step budget.

**Saving.** If capture completed, the config is saved even if a later step (e.g.
logout) fails -- a clean logout is cosmetic, the config is the deliverable. After
capture, `skip_first` then `capture_from` trim the leading noise, the dropped and
saved counts are logged, and `dump_config` writes the file.

## Model state machines

Every shipped template has its own state-machine reference, generated from the
`.tmpl` by `tools/gen-template-docs.pl`: the template settings, a Mermaid state
diagram (with a plain-text twin) and a states table. The index below links to each;
it is regenerated by `make doc`, so it always matches the `templates/` directory.
Status comes from each template's `# Note:` line -- "verified" means confirmed on
real hardware, "draft" means it still needs confirmation.

<!-- TEMPLATE-INDEX -->
| Model | Transport | Status |
|-------|-----------|--------|
| [3com-msr](templates/3com-msr.html) | telnet | draft |
| [acme](templates/acme.html) | telnet | draft |
| [aruba-cx-ssh](templates/aruba-cx-ssh.html) | ssh | draft |
| [cisco-asa](templates/cisco-asa.html) | ssh, telnet | draft |
| [cisco-cat](templates/cisco-cat.html) | telnet | draft |
| [cisco-ios](templates/cisco-ios.html) | ssh, telnet | verified |
| [cisco-iosxr](templates/cisco-iosxr.html) | telnet | draft |
| [cisco-pix](templates/cisco-pix.html) | telnet | draft |
| [cisco-sg300](templates/cisco-sg300.html) | telnet | draft |
| [comware-ssh](templates/comware-ssh.html) | ssh | draft |
| [coriant-8600](templates/coriant-8600.html) | telnet | draft |
| [dell](templates/dell.html) | telnet | draft |
| [dmswitch](templates/dmswitch.html) | telnet | draft |
| [fortigate](templates/fortigate.html) | telnet | draft |
| [hirschmann](templates/hirschmann.html) | telnet | verified |
| [junos](templates/junos.html) | telnet | draft |
| [mediant](templates/mediant.html) | telnet | draft |
| [mikrotik](templates/mikrotik.html) | telnet | draft |
| [nec-univerge-ix](templates/nec-univerge-ix.html) | telnet | draft |
| [nexus-ssh](templates/nexus-ssh.html) | ssh | draft |
| [parks](templates/parks.html) | telnet | draft |
| [planet-ssh](templates/planet-ssh.html) | ssh | verified |
| [procurve](templates/procurve.html) | ssh, telnet | verified |
| [riverstone](templates/riverstone.html) | telnet | draft |
| [tellabs-msr](templates/tellabs-msr.html) | telnet | draft |
| [terayon-os](templates/terayon-os.html) | telnet | draft |
| [zyxel](templates/zyxel.html) | telnet | verified |
<!-- /TEMPLATE-INDEX -->

<!--nav-group: Templates-->

## Writing a template

1. Capture a real session with `tools/record-session.pl` -- it produces a
   byte-accurate `.hex` and a readable `.txt` (see
   [Session capture tool](#session-capture-tool-record-sessionpl)).
2. Either write the template by hand from the `.txt`/`.hex`, or scaffold a draft
   with `generate_template.pl` (below) and edit it.
3. Set `transport`, the login states, the prompt (`prompt_head`/`prompt_tail`),
   the show command, and the capture markers.
4. Add `capture_from` (or `skip_first`) so the saved file starts at the real
   config.
5. Add `interrupt` lines for any menu/banner/confirmation screens, and `ignore`
   lines for genuinely volatile config lines (needs two captures minutes apart to
   identify).
6. Test against the device with the generic model; check the saved file and the
   `dropped`/`fetched` log lines.

See `templates/cisco-ios.tmpl` (telnet + SSH, clean CLI) and
`templates/procurve.tmpl` (menu/VT100, with `strip_ansi`, interrupts, a
menu-or-shell branch and `send_match`) for worked examples.

## Generating a template

```
tools/generate_template.pl -f SESSION.hex [-t ssh|telnet] [-o OUT.tmpl]
```

```railroad
cli-generate-template
`-f` (the capture to read) is required; `-t` and `-o` are optional.
```

It reconstructs the device and input streams from the `.hex`, infers the transport,
the prompt (host and tail), whether the device is VT100 (-> `strip_ansi` and an
escape-consuming `prompt_head`), and the show command that was typed. It emits an
annotated template with `# TODO` markers for the judgment calls a single capture
cannot reveal: which lines are volatile, the pager command, menu handling. **The
output is a draft to review and test, not a finished template.**

It also emits `prompt_settle_ms` and `type_delay_ms` as commented `# TODO` defaults
(more prominently for an SSH capture). These cannot be inferred from a `.hex` -- it
records bytes and read framing, not timing -- so they are left commented for the
operator to enable and tune only if a fetch proves flaky.

<!--nav-group: Notes-->

## Security

With `debug=on` the session debug log (`dump_log`) is written 0600, and passwords
sent via `send_secret` are kept out of it: the shared `print_secret` helper turns
`dump_log` off around the send and writes a marker. Under `type_delay_ms` the
secret is typed char-by-char and still kept out of the log.

Masking of secrets the DEVICE prints (config hashes, SNMP communities) is the
operator's job via `ignore` (or the `-m` option of `record-session.pl` when
capturing) -- review a debug log before sharing it. This is best effort.

> [!warn] Backups are sensitive
> The debug-log masking does **not** make a backup safe to share: the SAVED CONFIG
> itself contains the device's credentials -- and not always hashed. SNMP communities
> and some routing/VPN keys (BGP, OSPF, RADIUS/TACACS, IPsec pre-shared keys) are
> stored in cleartext, and Cisco "type 7" passwords are trivially reversible. Treat
> every backup as sensitive and restrict the repository directory, regardless of the
> debug setting.

## Limitations

- `transport=auto` is not implemented (use ssh or telnet).
- There is no escape-hatch to a named Perl helper: a device whose behaviour the
  state machine cannot express still needs a Perl model.
- The prompt learner assumes the prompt is a hostname token followed by
  `prompt_tail`; a device with a radically different prompt needs custom
  `prompt_head`/`prompt_tail`.
- `skip_first` is a fixed count; prefer `capture_from` when the preamble length
  varies between firmware versions.
- `generate_template.pl` scaffolds a template from a captured `.hex`, but its
  output is a DRAFT to review, not a finished model.
- Everything device-facing must be verified on real hardware; a capture shows one
  session, not every path a device can take.

## Upgrading from 9.64

The state-declaration syntax changed in 9.65: every state, including the
per-transport entry states, is now declared with the `state` keyword. A template
written for 9.64 or earlier must be migrated by prefixing each bare entry-state
header with `state`:

```
state_login_ssh        ->  state state_login_ssh
state_password_ssh     ->  state state_password_ssh
state_login_telnet     ->  state state_login_telnet
state_password_telnet  ->  state state_password_telnet
```

`goto` targets and other states are unchanged. Verify with
`fetchconfig.pl --check-template PATH`.
