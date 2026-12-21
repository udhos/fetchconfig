#! /usr/bin/perl -w
#
# fetchconfig - Retrieving configuration for multiple devices
# Copyright (C) 2006 Everton da Silva Marques
# Copyright (c) 2026 Rainer Tammer
#
# fetchconfig is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2, or (at your option)
# any later version.
#
# fetchconfig is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
# General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with fetchconfig; see the file COPYING. If not, write to the
# Free Software Foundation, Inc., 51 Franklin St, Fifth Floor, Boston,
# MA 02110-1301 USA.
#
# $Id: fetchconfig.pl,v 9.8 2026/08/26 12:00:00 tammer Exp $

use FindBin qw($Bin);
use Cwd ();
use File::Spec ();
use strict;

use lib "$FindBin::Bin/";

use fetchconfig::Logger;
use fetchconfig::Constants;
use fetchconfig::Mailer;
use fetchconfig::Report;
use fetchconfig::History;
use fetchconfig::model::Detector;
use fetchconfig::Tools;
use fetchconfig::Lock;
use fetchconfig::Rename;
use Getopt::Long qw(GetOptionsFromArray);

sub basename {
    my ($path) = @_;

    my @list;

    if ($^O eq 'MSWin32') {
	@list = split /\\/, $path;
    }
    else {
	@list = split /\//, $path;
    }

    pop @list;
}

my $me = basename($0);

my $log = fetchconfig::Logger->new({ prefix => $me });

# -v/-V/--version (print the version only) and -h/-?/--help are handled before
# the startup banner and before Getopt::Long, so -v/-V/--version emits ONLY the
# program version to STDOUT (nothing on STDERR) for scripts to parse, and
# -h/-?/--help prints only the help.
for my $a (@ARGV) {
    if ($a eq '-v' || $a eq '-V' || $a eq '--version') {
        print fetchconfig::Constants::version, "\n";
        exit 0;
    }
    if ($a eq '-h' || $a eq '-?' || $a eq '--help') {
        &usage_stdout;
        exit 0;
    }
}

$log->info('-----[fetchconfig]--------------------------------------------------------------------------------');
$log->info('version ' . fetchconfig::Constants::version);

my @device_file_list;
my @line_list;   # set by -line=: device table line(s) given directly on the command line

my $retrieve_dev_id;   # set by -g: enables config retrieval mode
my $retrieve_index = 1; # set by -n: 1 = latest, 2 = next most recent, ...
my $compare_index;      # set by -m: enables compare mode against -n
my $list_dev_id;        # set by -l: enables backup listing mode
my $zero_check_dev_id;  # set by -z: enables zero-byte backup check mode (single device)
my $zero_check_all;     # set by -Z: enables zero-byte backup check mode (all loaded devices)
my $suffix_check_dev_id; # set by -s: checks one device for inconsistent backup filename suffixes
my $suffix_check_all;    # set by -S: same, for every loaded device
my $orphan_check;       # set by -o: enables orphaned backup check mode
my $empty_check;        # set by -e: enables empty-directory check mode
my $orphan_delete;      # set by -D: also delete what -o (orphaned backups) or -e (empty directories) found (requires -o or -e)
my $orphan_test;        # set by -T: with -D, only show what would be deleted, don't delete (requires -D)
my $check_template;     # set by --check-template FILE: structural check of one template, then exit
my $template_syntax;    # set by --template-syntax FILE: print the template's '# syntax_style:' value, then exit
my $list_template;      # set by -t/--list-template: list available templates from all template_dir=
my $list_allowed_dirs;  # set by --list-allowed-dirs: list the directory: allowlist
my $list_credentials;   # set by --list-credentials: list/validate the pw: credential aliases
my $clean_lock_dir;     # set by --clean-lock-dir N: remove lock files older than N days, then exit
my $db_backfill;        # set by --db-backfill: reconstruct the history DB from on-disk backups, then exit
my $rename_device_id;   # set by --rename-device-id: rename a device id (table + backups + DB), then exit
my $rename_old;         # set by --old: the current device id to rename (with --rename-device-id)
my $rename_new;         # set by --new: the new device id (with --rename-device-id)
my $replay_db_change;   # set by --replay-db-change: drain the pending DB outbox ops, then exit
my $retrieve_out_file;  # set by -f: optional output file (default: stdout)
my $parallel = 1;       # set by -P N: number of concurrent fetch workers (1 = sequential, the default)

# Command-line options are parsed with Getopt::Long (core in every Perl).
# fetchconfig has always used single-dash, long-ish option names
# (-devices=, -line=, -P, -g, ...), so Getopt::Long is configured to match
# that exact syntax rather than the GNU "--long" default:
#   no_auto_abbrev  - "-d" must not be accepted as short for "-devices"
#   no_bundling     - "-Ze" is not "-Z -e"
#   no_ignore_case  - -s and -S, -z and -Z are distinct
#   pass_through    - an unknown option is left in @ARGV so we can report it
#                     with the historical "unexpected argument: X" message
#                     and exit 255, exactly as the hand-written loop did.
# -devices= and -line= accumulate (repeatable); -g/-l/-z/-s/-f/-n/-m/-P take
# a value. Getopt::Long accepts both "-g dev" and "-g=dev"; the old loop
# accepted only "-g dev", but "-g=dev" is a harmless superset.

# A parse or validation failure follows the historical path: log the error,
# print usage to STDERR, and die (which exits 255). Kept in one place.
my $opt_fail = sub {
    my ($msg) = @_;
    $log->error($msg);
    &usage;
    die "\n";
};

Getopt::Long::Configure(qw(no_auto_abbrev no_bundling no_ignore_case pass_through));

my $got = GetOptions(
    'devices=s' => \@device_file_list,
    'line=s'    => \@line_list,
    'g=s'       => \$retrieve_dev_id,
    'l=s'       => \$list_dev_id,
    'z=s'       => \$zero_check_dev_id,
    'Z'         => \$zero_check_all,
    's=s'       => \$suffix_check_dev_id,
    'S'         => \$suffix_check_all,
    'o'         => \$orphan_check,
    'e'         => \$empty_check,
    'D'         => \$orphan_delete,
    'T'         => \$orphan_test,
    'check-template=s' => \$check_template,
    'template-syntax=s' => \$template_syntax,
    't|list-template'  => \$list_template,
    'list-allowed-dirs' => \$list_allowed_dirs,
    'list-credentials' => \$list_credentials,
    'clean-lock-dir:i'  => \$clean_lock_dir,   # N days; :i => value optional (default 30)
    'db-backfill'       => \$db_backfill,
    'rename-device-id'  => \$rename_device_id,
    'old=s'             => \$rename_old,
    'new=s'             => \$rename_new,
    'replay-db-change'  => \$replay_db_change,
    'n=s'       => \$retrieve_index,   # validated as a positive integer below
    'm=s'       => \$compare_index,
    'P=s'       => \$parallel,
    'f=s'       => \$retrieve_out_file,
);

# pass_through leaves an unknown option (or a stray word) in @ARGV. Report
# the first one exactly as before. A value that looks like an option (e.g.
# "-s -f out") also lands here, because Getopt::Long will not consume the
# following "-f" as -s's value under these settings - it reports -s as
# missing its argument, which we translate to the historical message.
if (!$got) {
    # GetOptions already warned about the specific problem; map the common
    # "option requires an argument" case to the per-option message.
    $opt_fail->("error parsing command-line options");
}

# Under pass_through, a value-taking option given with no value is left in
# @ARGV untouched (e.g. "... -g" at end of line). Report it with the same
# per-option message the hand-written loop used, before the generic
# unexpected-argument check below.
my %needs_value_msg = (
    '-g' => "-g requires a device id/hostname argument",
    '-l' => "-l requires a device id/hostname argument",
    '-z' => "-z requires a device id/hostname argument",
    '-s' => "-s requires a device id/hostname argument (use -S to check every device)",
    '-f' => "-f requires a file argument",
    '-n' => "-n requires a positive integer argument",
    '-m' => "-m requires a positive integer argument",
    '-P' => "-P requires a positive number of parallel workers",
);
for my $tok (@ARGV) {
    $opt_fail->($needs_value_msg{$tok}) if exists $needs_value_msg{$tok};
}

# -s must take a device id, never an option: "-s -f out" gave -s the value
# "-f" (Getopt::Long consumes the next token), which the old loop rejected.
# Check that before the generic unexpected-argument report so the message
# and order match.
if (defined($suffix_check_dev_id) && ($suffix_check_dev_id eq '' || $suffix_check_dev_id =~ /^-/)) {
    $opt_fail->("-s requires a device id/hostname argument (use -S to check every device)");
}

if (@ARGV) {
    $opt_fail->("unexpected argument: $ARGV[0]");
}

# --- per-option value validation, preserving the old messages/exit code ---
if (defined($retrieve_dev_id) && $retrieve_dev_id eq '') {
    $opt_fail->("-g requires a device id/hostname argument");
}
if (defined($list_dev_id) && $list_dev_id eq '') {
    $opt_fail->("-l requires a device id/hostname argument");
}
if (defined($zero_check_dev_id) && $zero_check_dev_id eq '') {
    $opt_fail->("-z requires a device id/hostname argument");
}
if (defined($suffix_check_dev_id) && ($suffix_check_dev_id eq '' || $suffix_check_dev_id =~ /^-/)) {
    $opt_fail->("-s requires a device id/hostname argument (use -S to check every device)");
}
if (defined($retrieve_out_file) && $retrieve_out_file eq '') {
    $opt_fail->("-f requires a file argument");
}
if ($retrieve_index !~ /^\d+$/ || $retrieve_index < 1) {
    $opt_fail->("-n requires a positive integer argument");
}
if (defined($compare_index) && ($compare_index !~ /^\d+$/ || $compare_index < 1)) {
    $opt_fail->("-m requires a positive integer argument");
}
if ($parallel !~ /^\d+$/ || $parallel < 1) {
    $opt_fail->("-P requires a positive number of parallel workers");
}
if ($parallel > 1 && $^O eq 'MSWin32') {
    $log->info("-P > 1 is not supported on Windows (no fork); running sequentially (-P 1)");
    $parallel = 1;
}

# --check-template FILE: structurally validate one template and exit. This
# needs neither a device table nor a repository, so it dispatches before the
# "-devices required" check. It is a STRUCTURAL check only (grammar + the
# load-time validator: self-loops, goto targets, capture markers,
# reachability, transport entry); it does NOT verify the template against a
# real device.
if (defined($check_template)) {
    exit(check_template_file($check_template));
}

# --template-syntax FILE: print the template's declared syntax style (the
# value of a '# syntax_style: <value>' header comment) and exit. This is
# metadata for a config viewer (fetchconfig-web) to pick a highlighter; it
# has nothing to do with backing up a device. The value is a free-text
# token [A-Za-z0-9_-]+; an absent or empty declaration prints nothing.
if (defined($template_syntax)) {
    exit(template_syntax_of($template_syntax));
}

if ((@device_file_list < 1) && (@line_list < 1)) {
    $log->error("at least one -devices=filename or one -line=string is required");
    &usage;
    die "\n";
}

if ((grep { defined($_) } ($retrieve_dev_id, $list_dev_id, $zero_check_dev_id, $zero_check_all, $orphan_check, $empty_check, $suffix_check_dev_id, $suffix_check_all, $db_backfill, $rename_device_id, $replay_db_change)) > 1) {
    $log->error("-g, -l, -z, -Z, -o, -e, -s, -S, --db-backfill, --rename-device-id and --replay-db-change are mutually exclusive");
    &usage;
    die "\n";
}

# --old/--new belong to --rename-device-id, and it requires both.
if ((defined($rename_old) || defined($rename_new)) && !defined($rename_device_id)) {
    $log->error("--old and --new are only valid with --rename-device-id");
    &usage;
    die "\n";
}
if (defined($rename_device_id)) {
    if (!defined($rename_old) || $rename_old eq '' || !defined($rename_new) || $rename_new eq '') {
        $log->error("--rename-device-id requires --old <id> and --new <id>");
        &usage;
        die "\n";
    }
}

if (defined($compare_index)) {
    if (!defined($retrieve_dev_id)) {
	$log->error("-m requires -g to select a device");
	&usage;
	die "\n";
    }
    if ($compare_index <= $retrieve_index) {
	$log->error("-m ($compare_index) must be higher than -n ($retrieve_index)");
	&usage;
	die "\n";
    }
}

if (defined($orphan_delete)
    && !defined($orphan_check) && !defined($empty_check)
    && !defined($zero_check_dev_id) && !defined($zero_check_all)) {
    $log->error("-D requires -o, -e, -z or -Z");
    &usage;
    die "\n";
}

if (defined($orphan_test) && !defined($orphan_delete) && !defined($clean_lock_dir) && !defined($db_backfill)
    && !defined($rename_device_id) && !defined($replay_db_change)) {
    $log->error("-T requires -D (or --clean-lock-dir, --db-backfill, --rename-device-id, or --replay-db-change)");
    &usage;
    die "\n";
}

# Default device-lock directory: "<canonical dir of fetchconfig.pl>/.lock".
# Used when lock=yes and no lock_dir= is set. Resolved from the real path
# of the script directory so a symlinked install still locks in one place.
my $default_lock_dir = Cwd::realpath($FindBin::Bin);
$default_lock_dir = $FindBin::Bin unless defined $default_lock_dir;
$default_lock_dir .= '/.lock';
fetchconfig::model::Detector->init($log, $default_lock_dir);
fetchconfig::Report->init($log);

my $lookup_only = defined($retrieve_dev_id) || defined($list_dev_id) || defined($zero_check_dev_id) || defined($zero_check_all) || defined($orphan_check) || defined($empty_check) || defined($suffix_check_dev_id) || defined($suffix_check_all) || defined($list_template) || defined($list_allowed_dirs) || defined($list_credentials) || defined($template_syntax) || defined($clean_lock_dir) || defined($db_backfill) || defined($rename_device_id) || defined($replay_db_change);
if ($parallel > 1 && $lookup_only) {
    $log->error("-P applies to fetching only and cannot be combined with -g/-l/-z/-Z/-o/-e/-s/-S");
    &usage;
    die "\n";
}

foreach my $dev_file (@device_file_list) {
    &load_device_list($dev_file, $lookup_only);
}

my $line_num = 0;
foreach my $line (@line_list) {
    ++$line_num;
    &load_line($line, $line_num, $lookup_only);
}

fetchconfig::Tools->init(log => $log, me => $me);

# A directory: allowlist that failed to parse (a bad path, a system
# directory, a duplicate or unknown tag) must stop the run rather than
# continue with a silently reduced allowlist: the whole point of an
# allowlist is to restrict, and running with a partial one would defeat
# that. The individual errors were already logged at parse time; abort
# here, before any fetch or lookup. --list-allowed-dirs and --list-credentials
# are exempt - they exist precisely to report these errors (each exits 2 itself).
unless (defined($list_allowed_dirs) || defined($list_credentials)) {
    my @allow_err = fetchconfig::model::Detector->dir_allowlist_errors;
    if (@allow_err) {
        $log->error("refusing to run: the directory: allowlist has "
            . scalar(@allow_err) . " error(s) (see above); fix the device table"
            . " or run --list-allowed-dirs to review");
        exit 2;
    }
    # Malformed pw: credential-alias lines (bad kind, malformed alias name,
    # duplicate, directory:-tag clash, empty value) are recorded at parse time;
    # like a bad directory: line they must stop the run rather than silently drop
    # the alias (a later reference to it would fail per-device anyway). This also
    # surfaces them to fetchconfig-web's validate_table_with_fetchconfig.
    my @pw_err = fetchconfig::model::Detector->pw_errors;
    if (@pw_err) {
        $log->error("refusing to run: the pw: credential aliases have "
            . scalar(@pw_err) . " error(s) (see above); fix the device table");
        exit 2;
    }
}

if (defined($retrieve_dev_id)) {
    if (defined($compare_index)) {
	fetchconfig::Tools::compare_config($retrieve_dev_id, $retrieve_index, $compare_index, $retrieve_out_file);
    }
    else {
	fetchconfig::Tools::retrieve_config($retrieve_dev_id, $retrieve_index, $retrieve_out_file);
    }
    exit;
}

if (defined($list_dev_id)) {
    fetchconfig::Tools::list_backups($list_dev_id, $retrieve_out_file);
    exit;
}

if (defined($zero_check_dev_id)) {
    fetchconfig::Tools::check_zero_backups($zero_check_dev_id, $retrieve_out_file, $orphan_delete, $orphan_test);
    exit;
}

if (defined($zero_check_all)) {
    fetchconfig::Tools::check_zero_backups_all($retrieve_out_file, $orphan_delete, $orphan_test);
    exit;
}

if (defined($suffix_check_all)) {
    fetchconfig::Tools::check_suffix_consistency($retrieve_out_file);
    exit;
}

if (defined($suffix_check_dev_id)) {
    fetchconfig::Tools::check_suffix_consistency($retrieve_out_file, $suffix_check_dev_id);
    exit;
}

if (defined($empty_check)) {
    fetchconfig::Tools::check_empty_dirs($retrieve_out_file, $orphan_delete, $orphan_test);
    exit;
}

if (defined($orphan_check)) {
    fetchconfig::Tools::check_orphaned_backups($retrieve_out_file, $orphan_delete, $orphan_test);
    exit;
}

# --db-backfill: reconstruct the history DB from the backups already on disk
# (one backup_versions + backup_runs row per stored backup, backup_current for
# devices not yet recorded), then exit. Requires a db: line. -T previews counts.
if (defined($db_backfill)) {
    unless (fetchconfig::History->configured) {
        $log->error("--db-backfill requires a db: line in the device table");
        &usage;
        die "\n";
    }
    exit(fetchconfig::History->backfill($log, $orphan_test));
}

# --rename-device-id --old X --new Y [-T]: rename a device id in the device
# table, the on-disk backup tree, and (if db: is set) the history DB, then exit.
# The DB change is carried on the outbox and drained at the end of the command;
# if the DB is unreachable it stays queued (exit 1) for a later --replay-db-change
# or the next run. -T previews everything without writing.
if (defined($rename_device_id)) {
    exit(fetchconfig::Rename->run(
        log     => $log,
        old     => $rename_old,
        new     => $rename_new,
        dry_run => $orphan_test,
    ));
}

# --replay-db-change [-T]: drain any pending DB outbox operations (renames or
# stalled statistics) for every loaded device's repository, then exit. The
# lightweight catch-up after a DB outage; no fetching. -T previews what is pending.
if (defined($replay_db_change)) {
    unless (fetchconfig::History->configured) {
        $log->error("--replay-db-change requires a db: line in the device table");
        &usage;
        die "\n";
    }
    exit(fetchconfig::Rename->replay_db(log => $log, dry_run => $orphan_test));
}

if (defined($list_template)) {
    fetchconfig::Tools::list_templates($retrieve_out_file);
    exit;
}

if (defined($list_allowed_dirs)) {
    fetchconfig::Tools::list_allowed_dirs($retrieve_out_file);
    exit;
}

if (defined($list_credentials)) {
    fetchconfig::Tools::list_credentials($retrieve_out_file);
    exit;
}

# --clean-lock-dir [N]: remove *.lock files older than N days (default 30,
# minimum 1) from the lock directory, then exit. A lock file is only
# removed if it is NOT currently held (flock succeeds first), so an
# in-use lock is never deleted. The lock directory is the default
# <dir>/.lock, or the lock_dir=/directory: lock from a given -devices=.
if (defined($clean_lock_dir)) {
    my $days = $clean_lock_dir || 30;   # 0/omitted -> 30
    exit(fetchconfig::Tools::clean_lock_dir($days, $default_lock_dir, $orphan_test));
}

# Phase 2: fetch every registered device - sequentially (the default,
# device-table order, live output exactly as before), or with -P N
# concurrent worker processes.
&run_fetch_phase($parallel);

# Optional DB history (inert unless a "db:" line is set): write the per-run
# write-ahead spool and drain it. Parent-only, after every worker result has
# been replayed into the Mailer and BEFORE the summary mail (so the mail can
# report the outcome). Independent of "email:" - a run with no mail still
# writes history and logs the result.
fetchconfig::History->finish($log);

fetchconfig::Mailer->send_summaries($log);

$log->info("done");

# Exit 10 if any device requested locking but its lock directory could
# not be created or used. The backups that did run are still recorded;
# this signals the misconfiguration to the caller.
exit 10 if fetchconfig::model::Detector->lock_dir_failed;

# Exit 11 if a device with snmp_fatal=on had its SNMP inventory collection fail.
# The config backups are unaffected and still recorded; this only signals the
# inventory failure to the caller.
exit 11 if fetchconfig::model::Detector->snmp_fatal_failed;

exit;

sub check_template_file {
    my ($path) = @_;
    if (!defined($path) || $path eq '') {
        $log->error("--check-template requires a template file argument");
        return 2;
    }
    if (! -f $path) {
        $log->error("--check-template: file not found: $path");
        return 2;
    }
    if (!open(my $fh, '<', $path)) {
        $log->error("--check-template: cannot read $path: $!");
        return 2;
    } else {
        local $/;
        my $text = <$fh>;
        close $fh;
        require fetchconfig::model::GenericTemplateParser;
        my $t = fetchconfig::model::GenericTemplateParser->parse($text);
        my @errs = @{ $t->{errors} || [] };
        if (@errs) {
            $log->error("$path: NOT ok - " . scalar(@errs) . " error(s):");
            $log->error("  $_") for @errs;
            return 1;
        }
        $log->info("$path: ok (structural check only - verify against the real device)");
        return 0;
    }
}

sub template_syntax_of {
    my ($path) = @_;
    if (!defined($path) || $path eq '') {
        $log->error("--template-syntax requires a template file argument");
        return 2;
    }
    if (! -f $path) {
        $log->error("--template-syntax: file not found: $path");
        return 2;
    }
    if (!open(my $fh, '<', $path)) {
        $log->error("--template-syntax: cannot read $path: $!");
        return 2;
    } else {
        my $style;
        while (my $line = <$fh>) {
            # A "# syntax_style: <value>" header comment; value is a free-text
            # token [A-Za-z0-9_-]+. First match wins; case-insensitive key.
            if ($line =~ /^\s*#\s*syntax_style\s*:\s*([A-Za-z0-9_-]+)/i) {
                $style = $1;
                last;
            }
        }
        close $fh;
        # Print the value (or nothing if undeclared) to stdout, so a caller
        # like fetchconfig-web reads it directly. Log lines go to stderr, so
        # stdout carries only the value. Exit 0 if declared, 1 if not.
        if (defined($style)) {
            print "$style\n";
            return 0;
        }
        $log->debug("$path: no syntax_style declared");
        return 1;
    }
}

sub usage_text {
    my $t = '';
    $t .= "usage: $me [-v|-V] [-devices=file] [-line=string] [-P N]\n";
    $t .= "       $me [-devices=file] [-line=string] -g dev_id [-n N] [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -g dev_id -n N -m M [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -l dev_id [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -z dev_id [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -z dev_id -D [-T] [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -Z [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -Z -D [-T] [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -s dev_id [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -S [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -o [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -o -D [-T] [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -e [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] -e -D [-T] [-f file]\n";
    $t .= "       $me [-devices=file] [-line=string] --db-backfill [-T]\n";
    $t .= "       $me [-devices=file] --rename-device-id --old X --new Y [-T]\n";
    $t .= "       $me [-devices=file] --replay-db-change [-T]\n";
    $t .= "\n";
    $t .= "       -devices=file  device table file to load (repeatable); a relative name is looked for in the\n";
    $t .= "                      current directory first, then beside fetchconfig.pl (its own directory)\n";
    $t .= "       -P N           fetch with N parallel worker processes (default 1 = sequential, device-table\n";
    $t .= "                      order, live output). With N>1 each device's output is buffered and shown as one\n";
    $t .= "                      uninterrupted block when it finishes, in completion order; never interleaved.\n";
    $t .= "                      Fetching only - not combinable with -g/-l/-z/-Z/-o/-e/-s/-S. Size N by what the\n";
    $t .= "                      devices tolerate (login limits, AAA rate, links); 10-25 is typical.\n";
    $t .= "                      On Windows there is no fork; -P always runs sequentially.\n";
    $t .= "       -line=string   a single device table line given directly on the command line (repeatable)\n";
    $t .= "       -g dev_id      retrieve a backed up config for dev_id instead of fetching\n";
    $t .= "       -n N           select which backup to retrieve (1=latest, 2=next most recent, ...); default 1\n";
    $t .= "       -m M           compare backup N against the older backup M (M must be > N); output is a diff\n";
    $t .= "                      (needs an external diff; not supported on Windows)\n";
    $t .= "       -l dev_id      list all backed up configs for dev_id (mutually exclusive with -g/-z/-Z/-o)\n";
    $t .= "       -z dev_id      list backed up configs for dev_id that are 0 bytes long (mutually exclusive with -g/-l/-Z/-o);\n";
    $t .= "                      exits 1 if any are found, 0 if all backups are non-empty. With -D the listed zero-byte\n";
    $t .= "                      backup files are deleted (just the files; run -e -D afterwards to prune emptied dirs);\n";
    $t .= "                      -T previews. The exit status is still that of the check (1 if any were found)\n";
    $t .= "       -Z             same as -z, but checks every device loaded via -devices=/-line= (mutually exclusive with -g/-l/-z/-o);\n";
    $t .= "                      -D (optionally -T) deletes the zero-byte backups found, as for -z\n";
    $t .= "       -s dev_id      check dev_id for inconsistent backup filename suffixes (some backups with a suffix\n";
    $t .= "                      and some without, or differing suffixes) - see filename_append_suffix in the README\n";
    $t .= "                      (mutually exclusive with -g/-l/-z/-Z/-o/-e/-S); also compares the suffix the backups use\n";
    $t .= "                      against the configured filename_append_suffix. Exit: 0 consistent and matches,\n";
    $t .= "                      1 inconsistent (configured suffix not checked), 2 consistent but does not match\n";
    $t .= "       -S             same as -s, but checks every device loaded via -devices=/-line= (mutually exclusive\n";
    $t .= "                      with -g/-l/-z/-Z/-o/-s); consistency check only (no configured-suffix step);\n";
    $t .= "                      exits 1 if any device is inconsistent, 0 otherwise\n";
    $t .= "       -o             list backed up configs on disk that have no matching device in the currently\n";
    $t .= "                      loaded -devices=/-line= (mutually exclusive with -g/-l/-z/-Z); scans every\n";
    $t .= "                      repository= path configured by a currently loaded device; also lists an\n";
    $t .= "                      orphaned device's <dev_id>.status and <dev_id>.debug files at the repository\n";
    $t .= "                      root; exits 1 if any orphaned backups or status/debug files are found, 0 otherwise\n";
    $t .= "       -D             with -o: also DELETE the orphaned backup directories found, and the orphaned\n";
    $t .= "                      <dev_id>.status/<dev_id>.debug files; with -e: also DELETE\n";
    $t .= "                      the empty directories found; with -z or -Z: also DELETE the zero-byte backup\n";
    $t .= "                      files found (requires -o, -e, -z or -Z)\n";
    $t .= "       -T             with -o -D or -e -D: only show the delete commands, don't actually delete anything\n";
    $t .= "                      (requires -D) - use this first to preview what -D would remove; exit status is that\n";
    $t .= "                      of the plain check (-o / -e), i.e. 1 if anything was found\n";
    $t .= "       -e             list empty directories in every configured repository= path, in the\n";
    $t .= "                      <repo>/YYYYMM/YYYYMMDD/<dev_id>/ layout (mutually exclusive with -g/-l/-z/-Z/-o/-s/-S);\n";
    $t .= "                      exits 1 if any are found, 0 otherwise. With -D they are removed bottom-up - device\n";
    $t .= "                      dirs, then day dirs, then month dirs - each by one plain rmdir on its exact path, every\n";
    $t .= "                      command reported; -T with -e -D shows the commands without deleting\n";
    $t .= "       -t, --list-template   list the templates available in every template_dir= a loaded\n";
    $t .= "                      device configures (and the default dir); numbered, one per line; exits 0 if\n";
    $t .= "                      any template is found, 1 if none\n";
    $t .= "       --list-allowed-dirs   list the directory: allowlist from the device table (the\n";
    $t .= "                      repository/template directories that may be used), one TAB-separated\n";
    $t .= "                      row per entry: id, type, tag, path. Also lints: exits 0 if a\n";
    $t .= "                      directory: section exists and every entry is valid (well-formed and\n";
    $t .= "                      its path exists on disk), 1 if no section, 2 if an entry is invalid.\n";
    $t .= "                      A directory: section must cover all three types (repository, template,\n";
    $t .= "                      fetch_run); use \"directory: fetch_run none\" to forbid on_fetch_run.\n";
    $t .= "                      Honours -f.\n";
    $t .= "       --list-credentials    list the pw: credential aliases from the device table, one\n";
    $t .= "                      TAB-separated row per alias: id, kind, name (secret values are never\n";
    $t .= "                      shown). Also lints: exits 0 if every alias is well-formed and every\n";
    $t .= "                      credential reference resolves to a defined alias of the right kind,\n";
    $t .= "                      1 if none configured, 2 if a pw: line or a reference is invalid.\n";
    $t .= "                      Honours -f.\n";
    $t .= "       --clean-lock-dir [N]  remove device lock files older than N days (default 30, min 1)\n";
    $t .= "                             from the lock directory, then exit; with -T only show what would\n";
    $t .= "                             be removed. A held lock is never removed. Honours -devices= for\n";
    $t .= "                             a custom lock_dir=.\n";
    $t .= "       --check-template PATH  structurally check the generic-model template at PATH\n";
    $t .= "                      (grammar + the load-time validator: self-loops, goto targets, capture\n";
    $t .= "                      markers, reachability, transport entry) and exit. PATH must be the full\n";
    $t .= "                      path to the .tmpl file (a bare template name is not resolved, since the\n";
    $t .= "                      same name can exist in different template_dir directories). Needs no\n";
    $t .= "                      device table. Prints ok or the errors; exits 0 ok, 1 errors, 2 file\n";
    $t .= "                      problem. This is a STRUCTURAL check only - it does not verify the\n";
    $t .= "                      template against a real device.\n";
    $t .= "       --template-syntax PATH print the template's declared syntax style (the value of its\n";
    $t .= "                      # syntax_style: <token> header comment) to stdout, for a config viewer;\n";
    $t .= "                      exits 0 if declared, 1 if not. Backup behaviour is never affected.\n";
    $t .= "       --db-backfill         backfill the history database from the backups already on disk\n";
    $t .= "                      (requires a db: line): one backup_versions row (with sha1, recomputed\n";
    $t .= "                      from the file) and one backup_runs row per stored backup, plus\n";
    $t .= "                      backup_current for devices not yet recorded. Idempotent and repeatable;\n";
    $t .= "                      never overwrites a row a real run wrote. -T previews the counts without\n";
    $t .= "                      hashing or writing. Then exit.\n";
    $t .= "       --rename-device-id    rename a device id everywhere: the device-table line, the on-disk\n";
    $t .= "                      backup tree (every dated leaf directory and the backup files in it, plus the\n";
    $t .= "                      repository-root <id>.status/<id>.debug), and - if a db: line is set - the\n";
    $t .= "                      history database (carried on the outbox). Requires --old <current-id> and\n";
    $t .= "                      --new <new-id>; the new id must match the device-id rules and must not be in\n";
    $t .= "                      use (table, disk, or DB). The device-table file is locked while it runs.\n";
    $t .= "                      -T previews every change without writing. Exits 0 on success, 1 if the DB\n";
    $t .= "                      change was left queued (DB unreachable - apply it later with\n";
    $t .= "                      --replay-db-change), 2 on a validation or name-collision refusal.\n";
    $t .= "       --old X        with --rename-device-id: the current device id to rename\n";
    $t .= "       --new Y        with --rename-device-id: the new device id\n";
    $t .= "       --replay-db-change    drain any pending history-DB operations from the per-repository\n";
    $t .= "                      outbox (device-id renames or statistics left queued while the DB was down),\n";
    $t .= "                      for every loaded device's repository, then exit; no fetching. Requires a\n";
    $t .= "                      db: line. -T reports what is pending without applying it. Exits 0 if nothing\n";
    $t .= "                      is pending after the drain, 1 if ops remain (DB still unreachable).\n";
    $t .= "       -f file        write the result data (config/diff/listing rows) to file instead of stdout; log\n";
    $t .= "                      messages still go to stderr. A check that finds nothing writes an EMPTY file -\n";
    $t .= "                      that is the expected result; the outcome is in the exit status. Does NOT apply\n";
    $t .= "                      to --check-template, whose ok/error result is written to the log only\n";
    $t .= "       -v, --version  print the program version and exit\n";
    $t .= "       -?, -h, --help display this help and exit\n";
    $t;
}

#
# Usage text. usage() prints it to STDERR (used on errors, followed by
# die); usage_stdout() prints it to STDOUT and is used for a deliberate
# help request (-?, -h, --help), which exits 0.
#
sub usage {
    warn usage_text();
}

sub usage_stdout {
    print usage_text();
}

#
# Phase 2 driver. -P 1: plain loop over the devices in device-table
# order; every device's output streams live, as in every earlier
# version. -P N>1: a pool of N forked workers.
#
# Concurrency design (see README, PARALLEL FETCHING):
#  - The parent hands out ONE device at a time over a pipe to whichever
#    worker asks next, so a slow device never holds up a batch.
#  - Each worker is a fork of the fully loaded parent (models, device
#    table, options), so fetch_device() runs unchanged; nothing per
#    model had to be touched. Net::OpenSSH masters are per process.
#  - Output is ATOMIC PER DEVICE: while a worker fetches, its STDOUT
#    and STDERR are redirected into two per-device temporary files;
#    nothing reaches the real streams. When the device is done, the
#    worker tells the parent, and the PARENT alone copies the two
#    buffers to the real STDOUT/STDERR in one uninterrupted block. A
#    device's lines are therefore never interleaved with another's.
#    Blocks appear in completion order (not table order).
#  - Results: Mailer::record_result keeps its rows in-process, which a
#    worker cannot share. fetch_device() therefore runs with a hook
#    that makes record_result write the row to a per-device result
#    file instead; the parent reads it back and calls record_result
#    itself, so send_summaries, per-device to= bundling and the .status
#    file all happen in the parent exactly as before.
#  - A worker that dies (perl error, signal, OOM) is noticed through
#    waitpid; the device it held is recorded as failed so the mail and
#    status file still account for it.
#  - The repository is safe under concurrency: every device writes its
#    own <dev_id> directory, .status and .debug; only the shared date
#    directories are created by several workers, and make_path
#    tolerates an existing directory.
#
sub run_fetch_phase {
    my ($workers) = @_;

    my @devs = fetchconfig::model::Detector->device_ids_in_order;

    if ($workers <= 1) {
	foreach my $dev_id (@devs) {
	    fetchconfig::model::Detector->fetch_device($dev_id);
	}
	return;
    }

    $workers = scalar(@devs) if $workers > @devs && @devs > 0;
    $log->info("fetching " . scalar(@devs) . " device(s) with $workers parallel worker(s); output is shown per device, in completion order");

    require File::Temp;
    my $tmpdir = File::Temp::tempdir("fetchconfig-P-XXXXXX", TMPDIR => 1, CLEANUP => 1);

    # Lock file that serializes the shared work-queue readers (see below).
    my $qlock = "$tmpdir/.workq.lock";
    { open(my $lf, '>', $qlock) or die "create queue lock $qlock: $!"; close $lf; }

    # Work distribution: the parent writes dev_ids into one shared pipe, one
    # "\n"-terminated print each (one atomic write <= PIPE_BUF). Workers pull via
    # fetchconfig::Tools::dequeue, which takes an exclusive flock and reads the
    # line UNBUFFERED - so no worker's stdio buffer can slurp a chunk that starves
    # the others or splits a dev_id across two readers. A plain <$work_r> shared by
    # all workers would do exactly that at fleet scale.
    pipe(my $work_r, my $work_w) or die "pipe: $!";
    # Completion notifications: workers -> parent, one line per device
    # ("<dev_id>\t<status>").
    pipe(my $done_r, my $done_w) or die "pipe: $!";
    $done_w->autoflush(1); $work_w->autoflush(1);

    my %child;        # pid => 1

    my $shutdown = 0;
    local $SIG{INT} = local $SIG{TERM} = sub { $shutdown = 1; kill 'TERM', keys %child; };

    for my $w (1 .. $workers) {
	my $pid = fork();
	die "fork: $!" unless defined $pid;
	if ($pid == 0) {
	    # ---- worker ----
	    close $work_w; close $done_r;
	    $SIG{INT} = $SIG{TERM} = 'DEFAULT';
	    # Open the queue lock ourselves: an inherited descriptor would share one
	    # open-file-description (and thus one flock) across workers, defeating the
	    # mutex. Read-write ("+<"): AIX emulates flock via fcntl, where an
	    # exclusive lock needs a write-capable fd (Lock.pm opens its sidecar the
	    # same way). Pull one whole dev_id at a time under that lock, unbuffered.
	    open(my $qlock_fh, '+<', $qlock) or die "open queue lock $qlock: $!";
	    while (defined(my $dev_id = fetchconfig::Tools::dequeue($work_r, $qlock_fh))) {
		last if $dev_id eq '';
		my $base = "$tmpdir/$dev_id";
		# announce which device we hold (crash accounting), then
		# buffer all output for this device
		print $done_w "$dev_id\tstart\n";
		open(my $save_out, '>&', \*STDOUT) or die "dup STDOUT: $!";
		open(my $save_err, '>&', \*STDERR) or die "dup STDERR: $!";
		# Worker output holds the device's full log (and on_fetch_cat
		# config); create it owner-only regardless of the inherited umask.
		my $worker_umask = umask(077);
		open(STDOUT, '>', "$base.out") or die "open $base.out: $!";
		open(STDERR, '>', "$base.err") or die "open $base.err: $!";
		umask($worker_umask);
		STDOUT->autoflush(1); STDERR->autoflush(1);
		# results go to a file for the parent to replay
		fetchconfig::Mailer->set_result_sink("$base.res");
		eval { fetchconfig::model::Detector->fetch_device($dev_id); 1 }
		    or print STDERR "fetchconfig.pl: error: dev=$dev_id: worker exception: $@";
		fetchconfig::Mailer->set_result_sink(undef);
		open(STDOUT, '>&', $save_out); open(STDERR, '>&', $save_err);
		print $done_w "$dev_id\tdone\n";
	    }
	    exit 0;
	}
	$child{$pid} = 1;
    }
    close $work_r; close $done_w;

    # Feed the queue, then close it so idle workers exit.
    print $work_w "$_\n" for @devs;
    close $work_w;

    # Collect completions and replay each device's buffered output as
    # one block.
    my %pending = map { $_ => 1 } @devs;
    while (%pending) {
	my $line = <$done_r>;
	if (!defined($line)) { last; }          # all workers gone
	chomp $line;
	my ($dev_id, $what) = split /\t/, $line, 2;
	next if $what eq 'start';
	replay_device_block($tmpdir, $dev_id);
	delete $pending{$dev_id};
    }

    # Reap workers; a non-zero exit means one died mid-device.
    for my $pid (keys %child) {
	waitpid($pid, 0);
	if ($? != 0) {
	    $log->error("fetch worker pid=$pid exited abnormally (status " . ($? >> 8) . ", signal " . ($? & 127) . ")");
	}
    }

    # Any device that was started but never finished belonged to a
    # crashed worker: replay what it produced and record it as failed.
    for my $dev_id (sort keys %pending) {
	replay_device_block($tmpdir, $dev_id);
	my $info = fetchconfig::model::Detector->device_info($dev_id);
	$log->error("dev=$dev_id: fetch did not complete (worker died) - recorded as failed");
	fetchconfig::Mailer->record_result(
	    dev_id       => $dev_id,
	    dev_host     => $info ? $info->{dev_host} : '',
	    ts           => time,
	    elapsed      => 0,
	    repository   => $info ? $info->{model}->dev_option($info->{dev_opt_tab}, "repository") : undef,
	    changes_only => $info ? $info->{model}->dev_option($info->{dev_opt_tab}, "changes_only") : undef,
	    success      => 0,
	    size         => undef,
	    changed      => 'n/a',
	    to           => $info ? $info->{dev_opt_tab}->{to} : undef,
	    );
    }
}

#
# Copies a device's buffered STDERR and STDOUT to the real streams as
# one uninterrupted block (STDERR first: the log lines, then any
# on_fetch_cat output on STDOUT), then replays its result rows into
# Mailer::record_result and removes the buffers.
#
sub replay_device_block {
    my ($tmpdir, $dev_id) = @_;
    my $base = "$tmpdir/$dev_id";

    for my $pair (["$base.err", \*STDERR], ["$base.out", \*STDOUT]) {
	my ($file, $fh) = @$pair;
	if (open(my $in, '<', $file)) {
	    local $/;
	    my $data = <$in>;
	    close $in;
	    print {$fh} $data if defined($data) && length($data);
	}
    }
    fetchconfig::Mailer->replay_result_file("$base.res");
    unlink "$base.err", "$base.out", "$base.res";
}

#
# Resolve a -devices= argument to a path to open. A fully-qualified (absolute)
# path is used exactly as given. A relative name is looked for in the current
# working directory first, then beside fetchconfig.pl itself (FindBin) - so a
# run from another directory, e.g. a cron job, still finds a table that lives
# with the script, the same way the shipped templates/ dir is found. If neither
# exists the as-asked form is returned so the error names what was requested.
#
sub resolve_device_file {
    my ($filename) = @_;
    return $filename if File::Spec->file_name_is_absolute($filename);
    return $filename if -f $filename;                          # current directory
    my $beside = File::Spec->catfile($FindBin::Bin, $filename);
    return $beside if -f $beside;                              # beside the script
    return $filename;
}

sub load_device_list {
    my ($filename, $lookup_only) = @_;

    my $path = resolve_device_file($filename);

    # Serialize against an in-progress --rename-device-id, which holds an
    # EXCLUSIVE lock on this file (a "<devices>.lock" sidecar) while it rewrites
    # a device id. Take a SHARED lock for the brief parse; if a rename holds the
    # file, wait up to 2 s then abort rather than parse a table mid-change. If the
    # lock cannot be created at all (e.g. a read-only directory), proceed without
    # it so locking never breaks an otherwise-fine deployment.
    my ($dt_lock, $dt_st) = fetchconfig::Lock->acquire($path, exclusive => 0, timeout => 2);
    if ($dt_st eq 'timeout') {
        $log->error("could not read device list: $filename is locked by another operation"
            . " (a device-id rename in progress?) - try again");
        exit 2;
    }

    local *IN;

    if (!open(IN, '<', $path)) {
	if (File::Spec->file_name_is_absolute($filename)) {
	    $log->error("could not read device list: $filename: $!");
	}
	else {
	    $log->error("could not read device list: $filename (looked in the current directory and $FindBin::Bin): $!");
	}
	fetchconfig::Lock->release($dt_lock) if defined $dt_lock;
	return;
    }

    $log->debug("loading device list: $path");

    my $line_num = 0;

    while (<IN>) {
	chomp;

	++$line_num;

	#$log->debug("[$line_num] $_");

	next if (/^\s*(#|$)/);

        fetchconfig::model::Detector->parse($path, $line_num, $_, $lookup_only);
    }

    close IN;
    fetchconfig::Lock->release($dt_lock) if defined $dt_lock;
}

sub load_line {
    my ($line, $num, $lookup_only) = @_;

    $log->debug("loading line: line=$num [$line]");

    return if ($line =~ /^\s*(#|$)/);

    fetchconfig::model::Detector->parse('<cmdline>', $num, $line, $lookup_only);
}
