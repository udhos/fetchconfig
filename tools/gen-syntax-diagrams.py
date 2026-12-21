#!/usr/bin/env python3
#
# gen-syntax-diagrams.py - part of fetchconfig
# Copyright (c) 2026 Rainer Tammer
#
# fetchconfig is free software; you can redistribute it and/or modify it under
# the terms of the GNU General Public License as published by the Free Software
# Foundation; either version 2, or (at your option) any later version. See the
# file COPYING.
#
# Generate the IBM-style railroad (syntax) diagrams used by the documentation.
# Each diagram is written as a self-contained, self-styled SVG into
# tools/syntax-cache/<name>.svg; render-doc.py embeds it wherever a doc has a
#
#     ```railroad
#     <name>
#     optional caption text
#     ```
#
# fence (and md2html.py leaves a text placeholder in the plain-text companion).
# The SVGs are committed, so `make doc` needs no extra dependency; this script is
# only needed to REGENERATE them, and requires the "railroad-diagrams" package:
#
#     pip install railroad-diagrams
#     python3 tools/gen-syntax-diagrams.py
#
import io, os, sys

try:
    import railroad
    from railroad import (Diagram, Terminal, NonTerminal, Optional, Sequence,
                          Choice, OneOrMore)
except ImportError:
    sys.exit("error: the 'railroad-diagrams' package is required "
             "(pip install railroad-diagrams)")

OUTDIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'syntax-cache')

# --- small grammar fragments reused across diagrams -------------------------
def match():      # how a profile line selects a device
    return Choice(0, NonTerminal('enterprise number'),
                     NonTerminal('sysObjectID'),
                     NonTerminal('sysObjectID prefix'))

def field():      # the headline field an oid/override line fills
    return Choice(0, Terminal('model'), Terminal('serial'), Terminal('os_version'))

def oid_tok():    # a numeric OID, optionally a ".*" table-column base
    return Sequence(NonTerminal('numeric OID'), Optional(Terminal('.*'), skip=True))

# --- helpers for the command-line synopses ----------------------------------
# These build the "pick exactly one mode" shape: each operating mode is one
# branch of a Choice (so the diagram shows the modes are mutually exclusive),
# and the modifiers valid with that mode hang off its own path.
def _o(x):            return Optional(x, skip=True)            # [ x ]
def _v(flag, val):    return Sequence(Terminal(flag), NonTerminal(val))  # flag value
def _of():            return _o(_v('-f', 'file'))             # [ -f file ]
def _odt():           return _o(Sequence(Terminal('-D'), _o(Terminal('-T'))))  # [ -D [ -T ] ]
def _ot():            return _o(Terminal('-T'))               # [ -T ]

# --- the diagrams -----------------------------------------------------------
DIAGRAMS = {
    # snmp-profiles.conf directives
    'snmp-vendor': Diagram(
        Terminal('vendor'), match(), NonTerminal('canonical name')),
    'snmp-model': Diagram(
        Terminal('model'),
        Choice(0, NonTerminal('sysObjectID'), NonTerminal('sysObjectID prefix')),
        NonTerminal('model name')),
    'snmp-oid': Diagram(
        Terminal('oid'), field(), match(), oid_tok(),
        Optional(NonTerminal('extract regex'), skip=True)),
    'snmp-override': Diagram(
        Terminal('override'), field(), match(),
        Choice(0, Terminal('sysdescr'), Terminal('entdescr'), Terminal('entmodel'),
                  Terminal('entserial'), oid_tok()),
        Optional(NonTerminal('extract regex'), skip=True)),
    'snmp-members': Diagram(
        Terminal('members'), match(),
        Sequence(Terminal('serial='), NonTerminal('column OID')),
        Optional(Sequence(Terminal('model='), NonTerminal('column OID')), skip=True),
        Optional(Sequence(Terminal('name='),  NonTerminal('column OID')), skip=True),
        Optional(Sequence(Terminal('os='),    NonTerminal('column OID')), skip=True)),

    # the device table (-devices= file)
    'devtable-line': Diagram(
        Choice(0,
            Sequence(Terminal('default:'), NonTerminal('model'),
                     Optional(NonTerminal('options'), skip=True)),
            Sequence(NonTerminal('model'), NonTerminal('dev-unique-id'),
                     NonTerminal('device-host'),
                     Optional(NonTerminal('options'), skip=True)),
            NonTerminal('control directive'))),
    'devtable-options': Diagram(
        OneOrMore(
            Sequence(NonTerminal('option'), Terminal('='), NonTerminal('value')),
            repeat=Terminal(','))),
    'devtable-directives': Diagram(
        Choice(0,
            Sequence(Terminal('email:'), NonTerminal('sender / recipients / server')),
            Sequence(Terminal('db:'), NonTerminal('DSN + options')),
            # directory: either <any type> $TAG path, or the two "none" forms
            # (fetch_run none / report none) -- $TAG and path are mandatory
            # otherwise.
            Sequence(Terminal('directory:'),
                     Choice(0,
                         Sequence(Choice(0, Terminal('repository'), Terminal('template'),
                                            Terminal('fetch_run'), Terminal('report'),
                                            Terminal('lock')),
                                  NonTerminal('$TAG'), NonTerminal('path')),
                         Sequence(Choice(0, Terminal('fetch_run'), Terminal('report')),
                                  Terminal('none')))),
            Sequence(Terminal('pw:'),
                     Choice(0, Terminal('user'), Terminal('pass')),
                     NonTerminal('$Alias'), NonTerminal('value')))),

    # --- command-line synopses (one per CLI tool) ---------------------------
    # These diagrams show which options go TOGETHER. The operating modes are the
    # branches of a Choice, so the diagram follows exactly ONE mode path: modes
    # that cannot be combined are separate branches, and only the modifiers valid
    # with a mode hang off that mode's path. Standalone info flags
    # (-v/-V/--version, -h/--help) and the device-table-free template checks are
    # their own top-level branches. The structure follows fetchconfig.pl's own
    # argument validation: the mutual-exclusion set; -m needs -g; -D needs
    # -z/-Z/-o/-e; -T needs -D (or a db/rename/clean mode); -P is fetch-only.
    'cli-fetchconfig': Diagram(
        Terminal('fetchconfig.pl'),
        Choice(4,
            # standalone, no device table
            Terminal('-v | -V | --version'),
            Terminal('-h | -? | --help'),
            _v('--check-template', 'path'),
            _v('--template-syntax', 'path'),
            # operational: at least one device source, then exactly one mode
            Sequence(
                OneOrMore(Choice(0,
                    Sequence(Terminal('-devices='), NonTerminal('file')),
                    Sequence(Terminal('-line='), NonTerminal('text')))),
                Choice(0,
                    _o(_v('-P', 'N')),                                   # fetch all devices
                    Sequence(Terminal('-g'), NonTerminal('dev-id'),
                             _o(Sequence(Terminal('-n'), NonTerminal('N'),
                                         _o(_v('-m', 'M')))),
                             _of()),
                    Sequence(Terminal('-l'), NonTerminal('dev-id'), _of()),
                    Sequence(Terminal('-z'), NonTerminal('dev-id'), _odt(), _of()),
                    Sequence(Terminal('-Z'), _odt(), _of()),
                    Sequence(Terminal('-s'), NonTerminal('dev-id'), _of()),
                    Sequence(Terminal('-S'), _of()),
                    Sequence(Terminal('-o'), _odt(), _of()),
                    Sequence(Terminal('-e'), _odt(), _of()),
                    Sequence(Terminal('-t | --list-template'), _of()),
                    Sequence(Terminal('--list-allowed-dirs'), _of()),
                    Sequence(Terminal('--list-credentials'), _of()),
                    Sequence(Terminal('--db-backfill'), _ot()),
                    Sequence(Terminal('--rename-device-id'),
                             Terminal('--old'), NonTerminal('dev-id'),
                             Terminal('--new'), NonTerminal('dev-id'), _ot()),
                    Sequence(Terminal('--replay-db-change'), _ot()),
                    Sequence(Terminal('--clean-lock-dir'),
                             _o(NonTerminal('days')), _ot()),
                ))),
    ),

    'cli-fc-snmp-inventory': Diagram(
        Terminal('fc-snmp-inventory.pl'),
        Choice(2,
            Terminal('-V | --version'),
            Terminal('-h | --help'),
            Sequence(
                # common options, any combination
                _o(OneOrMore(Choice(0,
                    _v('-p', 'port'), _v('-t', 'timeout'), _v('-r', 'retries'),
                    _v('-P', 'profile'),
                    Sequence(Terminal('-i'), _o(Terminal('-b')))))),   # -b only with -i
                # credentials: SNMP v1/v2c (community) OR v3 (user + auth/priv)
                Choice(0,
                    Sequence(_o(Sequence(Terminal('-v'), NonTerminal('1 | 2c'))),
                             _o(_v('-c', 'community'))),
                    Sequence(Terminal('-v'), Terminal('3'),
                             Terminal('-u'), NonTerminal('user'),
                             _o(_v('-l', 'level')),
                             _o(Sequence(Terminal('-a'), NonTerminal('md5 | sha'))),
                             _o(_v('-A', 'authpass')),
                             _o(Sequence(Terminal('-x'), NonTerminal('des | aes'))),
                             _o(_v('-X', 'privpass')))),
                NonTerminal('HOST'),
            )),
    ),

    'cli-record-session': Diagram(
        Terminal('record-session.pl'),
        Choice(2,
            Terminal('--help'),
            Terminal('-V | --version'),
            Sequence(
                Terminal('-h'), NonTerminal('host'),                 # required
                _o(OneOrMore(Choice(0,
                    _v('-o', 'base'), _v('-m', 'secret'),
                    Terminal('--no-auto-secrets'), _v('--timeout', 'N')))),
                # transport: ssh (with -u/-p) or telnet (neither)
                Choice(0,
                    Sequence(_o(Terminal('-t ssh')),
                             _o(_v('-u', 'user')),
                             _o(Sequence(Terminal('-p'), _o(NonTerminal('password'))))),
                    Terminal('-t telnet')))),
    ),

    'cli-generate-template': Diagram(
        Terminal('generate_template.pl'),
        Choice(2,
            Terminal('--help'),
            Terminal('-V | --version'),
            Sequence(
                Terminal('-f'), NonTerminal('session.hex'),          # required
                _o(Sequence(Terminal('-t'), Choice(0, Terminal('ssh'), Terminal('telnet')))),
                _o(_v('-o', 'out.tmpl')))),
    ),
}

def main():
    os.makedirs(OUTDIR, exist_ok=True)
    for name, d in sorted(DIAGRAMS.items()):
        buf = io.StringIO()
        d.writeStandalone(buf.write)      # self-contained SVG with embedded <style>
        svg = buf.getvalue()
        with io.open(os.path.join(OUTDIR, name + '.svg'), 'w', encoding='utf-8') as f:
            f.write(svg)
        print('wrote', os.path.join('tools', 'syntax-cache', name + '.svg'))
    print('%d diagram(s)' % len(DIAGRAMS))

if __name__ == '__main__':
    main()
