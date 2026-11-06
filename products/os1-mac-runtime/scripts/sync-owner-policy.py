#!/usr/bin/env python3
"""Refresh the latest explicitly named RCC engine note; no credentials or R2 writes.
Atomic, private, content addressed. No model calls and no silent full-text truncation.
"""
import argparse, fcntl, hashlib, json, math, os, pathlib, re, stat, subprocess, sys, time
OSA_TIMEOUT_SECONDS = 20
def osa(text, timeout=OSA_TIMEOUT_SECONDS):
    return subprocess.run(['/usr/bin/osascript','-e',text],capture_output=True,text=True,timeout=timeout,check=True).stdout.rstrip('\n')

# Live refresh remains bounded and fail-closed. Non-timeout reconnect errors
# may retry once outside the lock, but AppleEvent/process timeouts never pile
# another query onto Notes. Dispatch may explicitly select --cached-if-valid:
# this uses only the already-certified version within the existing 24 h limit,
# never calls it latest, and starts one detached recertifier. A known change,
# revocation, permission or integrity failure blocks that cache immediately.
RETRY_DELAY_SECONDS = 15
CACHE_MAX_AGE_SECONDS = 86_400  # same upper bound as OwnerPolicySnapshot.load
REFRESH_COOLDOWN_SECONDS = 60
LOCK_WAIT_SECONDS = 1
REFRESH_BUDGET_SECONDS = 95
# AppleEvent timed out, application isn't running, connection is invalid.
TRANSIENT_NOTES_ERRORS = ('(-1712)', '(-600)', '(-609)')

def notes_timeout(error):
    return isinstance(error, subprocess.TimeoutExpired) or (
        isinstance(error, subprocess.CalledProcessError) and isinstance(error.stderr, str)
        and '(-1712)' in error.stderr)

def transient_notes_failure(error):
    if isinstance(error, subprocess.TimeoutExpired): return True
    return isinstance(error, subprocess.CalledProcessError) and isinstance(error.stderr, str) \
        and any(code in error.stderr for code in TRANSIENT_NOTES_ERRORS)

class RefreshBudgetExhausted(subprocess.SubprocessError):
    """The refresh budget ran out before the next Notes query could be sent (a
    long sync.lock wait, or earlier queries and the retry used it up). That
    query was never sent, so this is not its timeout; fail closed, never
    retried. refresh_locked names the unsent query (os1_query), whether any
    query was sent in this refresh (os1_sent) and an earlier Notes failure it
    swallowed in this refresh (os1_earlier), so the cause stays honest."""

def bounded_osa(deadline, clock=time.monotonic, run=osa):
    # No single Notes query outlives the refresh budget.
    def call(text):
        remaining = deadline - clock()
        if remaining < 1: raise RefreshBudgetExhausted()
        return run(text, timeout=min(OSA_TIMEOUT_SECONDS, remaining))
    return call

def one_line(text, limit=200, keep_end=False):
    lines = [l.strip() for l in str(text).splitlines() if l.strip()]
    line = ''.join(c if c.isprintable() else ' ' for c in (lines[-1] if lines else ''))
    if len(line) <= limit: return line
    return '...'+line[-(limit-3):] if keep_end else line[:limit]

def osascript_error_code(line):
    # osascript ends its message with Apple's error number, e.g. "(-1728)".
    found = re.search(r'\((-?[0-9]{1,6})\)\s*$', line)
    return found.group(1) if found else None

def describe(error):
    # The cause, bounded and on one line, the discriminating part first:
    # the Swift caller records each stderr line capped, and Apple's error code
    # is what tells two causes apart. osascript's stderr carries Apple's error
    # text and code, never the note's text (that is stdout only).
    if isinstance(error, RefreshBudgetExhausted):
        query = getattr(error, 'os1_query', None) or 'the next Notes query'
        earlier = getattr(error, 'os1_earlier', None)
        if earlier:
            # 2026-10-05 review: a swallowed Notes timeout used up the budget;
            # the cause must point at Notes, not say nothing was asked.
            return 'RefreshBudgetExhausted: '+earlier+'; refresh time budget then exhausted before '+query
        if getattr(error, 'os1_sent', None) is False:
            return 'RefreshBudgetExhausted: refresh time budget exhausted before querying Notes'
        return 'RefreshBudgetExhausted: refresh time budget exhausted before '+query
    if isinstance(error, subprocess.CalledProcessError):
        # The end of the line holds the code; keep it when the line is long.
        line = one_line(error.stderr or '', keep_end=True)
        code = osascript_error_code(line)
        return ('osascript error '+code+' (exit '+str(error.returncode)+')' if code
                else 'osascript exit '+str(error.returncode))+': '+line
    if isinstance(error, subprocess.TimeoutExpired):
        cause = 'Notes did not answer within '+str(int(error.timeout or 0))+' s'
    elif isinstance(error, OSError):
        cause = one_line(error.strerror or '')
    else:
        cause = one_line(error)
    return type(error).__name__+': '+cause

def failure_message(error, retried):
    # Cause first, then what OS-1 did about it.
    return (describe(error)+'; owner policy refresh rejected'
            +('; retried once after '+str(RETRY_DELAY_SECONDS)+' s' if retried else '')
            +'; existing snapshot retained.')
def sha(s): return hashlib.sha256(s.encode()).hexdigest()
def write(root, name, body):
    p=root/name; tmp=root/(name+'.'+str(os.getpid())+'.tmp')
    fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,'w') as f:
        f.write(body)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp,p)

def latest_note(index):
    rows=[r.split('\t') for r in index.splitlines() if '\t' in r]
    if not rows: raise ValueError('No canonical RCC engine note available')
    for row in rows:
        if len(row)!=2 or not row[0].startswith('x-coredata://') or any(c in row[0] for c in ['"', '\\', '\r', '\n']):
            raise ValueError('Invalid note identity')
        timestamp=float(row[1])
        if not math.isfinite(timestamp) or timestamp<0 or not timestamp.is_integer():
            raise ValueError('Invalid note modification time')
        row[1]=str(int(timestamp))
    newest=max(int(r[1]) for r in rows)
    candidates=set(tuple(r) for r in rows if int(r[1])==newest)
    if len(candidates)!=1: raise ValueError('Canonical note tie requires resolution')
    return next(iter(candidates))

# Bulk property reads: two Apple Events for the matching list instead of
# N lazy note-property roundtrips. Same live index, tie and capture-race gates.
INDEX_SCRIPT = 'with timeout of 15 seconds\n tell application "Notes"\n set noteIDs to id of (every note whose name contains "RCC ENGINE v26")\n set noteDates to modification date of (every note whose name contains "RCC ENGINE v26")\n set verifyIDs to id of (every note whose name contains "RCC ENGINE v26")\n if noteIDs is not equal to verifyIDs then error "Canonical index changed during bulk read"\n end tell\n set epoch to current date\n set year of epoch to 1970\n set month of epoch to January\n set day of epoch to 1\n set time of epoch to 0\n set rows to ""\n repeat with i from 1 to count of noteIDs\n set rows to rows & (item i of noteIDs) & tab & ((item i of noteDates) - epoch) & linefeed\n end repeat\n return rows\nend timeout'

def cached_latest_script(note, modified):
    # Optimization only: unsupported identities/clocks use the original index.
    # Strict interpolation grammar; never quote or coerce arbitrary pointer data.
    if not isinstance(note, str) or re.fullmatch(
        r'x-coredata://[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/ICNote/p[0-9]{1,20}', note) is None:
        return None
    if not isinstance(modified, str) or re.fullmatch(r'[0-9]{1,12}', modified) is None:
        return None
    stamp = int(modified)
    if str(stamp) != modified or not math.isfinite(float(stamp)):
        return None
    # Same AppleScript epoch arithmetic and whole-second frame as INDEX_SCRIPT.
    # Exactly [note] proves its membership/time bucket and absence of another
    # matching note at or above that bucket. Same-second edits were already
    # invisible to the original cached ID/integer-time comparison.
    return '''with timeout of 15 seconds
 set epoch to current date
 set year of epoch to 1970
 set month of epoch to January
 set day of epoch to 1
 set time of epoch to 0
 set cachedID to "'''+note+'''"
 set lowerDate to epoch + '''+modified+'''
 set upperDate to lowerDate + 1
 tell application "Notes"
  set noteIDs to id of (every note whose name contains "RCC ENGINE v26" and ((id is cachedID and modification date is greater than or equal to lowerDate and modification date is less than upperDate) or (id is not cachedID and modification date is greater than or equal to lowerDate)))
 end tell
 if class of noteIDs is not list then error "Unsupported canonical note ID list"
 if (count of noteIDs) is not 1 then return ""
 if class of (item 1 of noteIDs) is not text then error "Unsupported canonical note identity"
 if item 1 of noteIDs is cachedID then return cachedID
 return ""
end timeout'''

def verified_cached_source(ROOT, old):
    digest=old.get('sourceSHA256', '')
    if not isinstance(digest, str) or len(digest)!=64 or any(c not in '0123456789abcdef' for c in digest) or old.get('sourceFile')!=digest+'.txt':
        raise ValueError('Invalid cached source path')
    path=ROOT/old['sourceFile']
    if path.is_symlink() or path.stat().st_size>4_000_000:
        raise ValueError('Invalid cached source')
    source=path.read_text()
    if sha(source)!=digest: raise ValueError('Cached source integrity failure')
    return source

# An unchanged, recently certified snapshot is not rewritten. The Swift
# loader accepts a certification up to 24 h old; re-certify hourly.
RECERTIFY_SECONDS = 3600

def swallowed_notes_failure(error, query):
    # One line for a transient Notes failure refresh_locked swallowed.
    if isinstance(error, subprocess.TimeoutExpired):
        return 'Notes query timed out ('+query+')'
    code = osascript_error_code(one_line(getattr(error, 'stderr', '') or '', keep_end=True))
    return 'Notes query failed'+(' with osascript error '+code if code else '')+' ('+query+')'

def cached_note_metadata_script(note, modified):
    if cached_latest_script(note, modified) is None: return None
    return '''with timeout of 15 seconds
 set epoch to current date
 set year of epoch to 1970
 set month of epoch to January
 set day of epoch to 1
 set time of epoch to 0
 tell application "Notes"
  set targetNote to note id "'''+note+'''"
  set targetName to name of targetNote
  if targetName does not contain "RCC ENGINE v26" then return "not_canonical"
  set targetDate to modification date of targetNote
 end tell
 return "'''+note+'''" & tab & (targetDate - epoch)
end timeout'''


class RefreshCooldown(subprocess.SubprocessError):
    """A recent unavailable Notes call is cooling down; no Apple event sent."""


class RefreshInProgress(subprocess.SubprocessError):
    """Another certifier owns the same policy; no duplicate Apple event is sent."""


def private_root(root):
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = root.lstat()
    if root.is_symlink() or not root.is_dir() or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('Policy root must be private and owner-controlled')


def read_record(path, maximum=64_000):
    if path.is_symlink() or path.stat().st_size > maximum:
        raise ValueError('Invalid policy record path')
    result = json.loads(path.read_text())
    if not isinstance(result, dict): raise ValueError('Invalid policy record')
    return result


def refresh_status(root):
    path = root/'refresh-status.json'
    if not path.exists() and not path.is_symlink(): return {}
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('Refresh marker must be a private owner-controlled regular file')
    result = read_record(path, maximum=4_096)
    observed = result.get('observedAt')
    if result.get('schema') != 1 or isinstance(result.get('schema'), bool) \
            or result.get('outcome') not in ['certified','unavailable','invalid','observed_change'] \
            or type(result.get('cacheBlocked')) is not bool \
            or isinstance(observed, bool) or not isinstance(observed, (int,float)) \
            or not math.isfinite(observed) or observed <= 0 or observed > time.time()+60:
        raise ValueError('Invalid policy refresh marker')
    return result


def live_refresh_status(root):
    # Build 449 review (2026-11-06): live certification is the only repair for
    # a marker nothing else may rewrite (copied 0644, another owner, a clock
    # stepped back past observedAt). On the live path such a marker counts as
    # a block with no cooldown, and a successful certification replaces it.
    # Cached use (verified_snapshot) and Swift's load still refuse it.
    try: return refresh_status(root)
    except (ValueError, OSError): return {'outcome': 'invalid', 'cacheBlocked': True}


def mark_status(root, outcome, now, *, blocked=False):
    # A transport failure never clears a previously observed change/revocation;
    # an unreadable previous marker counts as one.
    previous = live_refresh_status(root)
    blocked = blocked or (previous.get('cacheBlocked') is True and outcome != 'certified')
    write(root, 'refresh-status.json', json.dumps(dict(schema=1, outcome=outcome,
        cacheBlocked=blocked, observedAt=now()), separators=(',', ':'))+'\n')


def acquire_refresh_lock(root, clock, sleep, until=None, state=None):
    # No Notes query is sent while waiting. `until` bounds the wait (default
    # LOCK_WAIT_SECONDS); `state['waited']` records that another certifier
    # held the lock, so the caller can reuse what it certified.
    path = root/'sync.lock'
    if path.is_symlink(): raise ValueError('Policy lock must not be a symlink')
    fd = os.open(path, os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW, 0o600)
    lock = os.fdopen(fd, 'a')
    deadline = until if until is not None else clock()+LOCK_WAIT_SECONDS
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX|fcntl.LOCK_NB)
            return lock
        except BlockingIOError:
            if state is not None: state['waited'] = True
            if clock() >= deadline:
                lock.close()
                raise RefreshInProgress('Policy certification already in progress; no Notes query sent')
            sleep(0.05)


def certified_during_wait(root, since, now):
    # Another certifier held sync.lock while this call waited: when it
    # certified (a 'certified' marker written after this call began, not
    # blocked) and the snapshot verifies, reuse it with no Notes query.
    try: status = refresh_status(root)
    except (ValueError, OSError): return None
    observed = status.get('observedAt')
    if status.get('outcome') != 'certified' or status.get('cacheBlocked') is not False \
            or isinstance(observed, bool) or not isinstance(observed, (int,float)) \
            or not math.isfinite(observed) or observed < since:
        return None
    try: p = verified_snapshot(root, now)
    except (ValueError, OSError): return None
    return {k:p[k] for k in ['sourceSHA256','projectionSHA256','checkedAt']}


def refresh(root, run_osa=None, now=time.time, sleep=time.sleep, clock=time.monotonic,
            report=lambda line: print(line, file=sys.stderr, flush=True), targeted=None, osa_runner=osa):
    # `targeted` (default: the real transport) and `osa_runner` let fixtures
    # run the production path with a fake osascript: no fixture reaches Notes.
    deadline = clock() + REFRESH_BUDGET_SECONDS
    started_at = now()
    real_transport = run_osa is None
    if targeted is None: targeted = real_transport
    if run_osa is None: run_osa = bounded_osa(deadline, clock, run=osa_runner)
    private_root(root)
    def respect_cooldown():
        status = live_refresh_status(root)
        observed = status.get('observedAt')
        if status.get('outcome') == 'unavailable' and isinstance(observed, (int,float)) \
                and not isinstance(observed, bool) and math.isfinite(observed) \
                and 0 <= now()-observed < REFRESH_COOLDOWN_SECONDS:
            raise RefreshCooldown('Notes unavailable; certification cooldown active; no Notes query sent')
    if real_transport: respect_cooldown()
    retried = False
    trace = {'sent': 0, 'swallowed': None}
    while True:
        try:
            # Build 449 review (2026-11-06): a concurrent certifier (the
            # background recertifier, the app's warmup, a parallel run) is
            # waited for, not failed after 1 s, leaving this refresh time for
            # one bounded query of its own; what it certified is reused.
            waiting = {'waited': False}
            with acquire_refresh_lock(root, clock, sleep, until=deadline-OSA_TIMEOUT_SECONDS, state=waiting):
                if waiting['waited']:
                    reused = certified_during_wait(root, started_at, now)
                    if reused is not None: return reused
                    # The holder could not reach Notes just now: no query piles
                    # onto Notes' queue inside the cooldown (the original
                    # backlog failure mode), the same as before the wait.
                    if real_transport: respect_cooldown()
                try:
                    result = refresh_locked(root, run_osa, now, trace, targeted=targeted)
                    mark_status(root, 'certified', now)
                    return result
                except (ValueError, SystemExit):
                    mark_status(root, 'invalid', now, blocked=True)
                    raise
                except (OSError, subprocess.SubprocessError) as error:
                    # An unavailable transport is not evidence of a changed policy.
                    # Permission denial is observable invalid authority, not availability.
                    denied = isinstance(error, subprocess.CalledProcessError) and \
                        '(-1743)' in (error.stderr or '')
                    mark_status(root, 'unavailable', now, blocked=denied)
                    raise
        except subprocess.SubprocessError as error:
            # After an AppleEvent timeout, Notes may still have queued work.
            # Do not immediately pile a second index or retry onto that queue.
            if retried or notes_timeout(error) or not transient_notes_failure(error) \
                    or deadline-clock() < RETRY_DELAY_SECONDS+OSA_TIMEOUT_SECONDS:
                error.os1_retried = retried
                raise
            retried = True
            report(describe(error)+'; Notes query failed, retrying once in '+str(RETRY_DELAY_SECONDS)+' s.')
        sleep(RETRY_DELAY_SECONDS)


def verified_snapshot(root, now=time.time):
    private_root(root)
    status = refresh_status(root)
    if status.get('cacheBlocked') is True:
        raise ValueError('A policy change/revocation or integrity failure requires live certification')
    active = root/'active.json'
    p = read_record(active)
    source = verified_cached_source(root, p)
    checked = p.get('checkedAt')
    current = now()
    if isinstance(checked, bool) or not isinstance(checked, (int,float)) or not math.isfinite(checked) \
            or checked > current+60 or current-checked > CACHE_MAX_AGE_SECONDS:
        raise ValueError('Policy certification expired or invalid')
    if p.get('schema') != 1 or not isinstance(p.get('projection'), str) or not p['projection'] \
            or len(p['projection'].encode()) > 24_000 or not isinstance(p.get('routing'), str) \
            or not p['routing'] or len(p['routing'].encode()) > 3_000 \
            or p.get('projectionSHA256') != sha(p['routing']+'\n'+p['projection']):
        raise ValueError('Policy projection integrity failure')
    if not 1000 < len(source.encode()) <= 4_000_000 or 'REVAS' not in source:
        raise ValueError('Invalid cached canonical source')
    # A background certifier may have discovered a change during our file reads.
    if refresh_status(root).get('cacheBlocked') is True:
        raise ValueError('Policy changed while the cached snapshot was being verified')
    return p


def start_background_refresh(root, now=time.time, popen=subprocess.Popen):
    # A cached run is explicitly LAST CERTIFIED, not latest Notes. Its 24 h
    # validity never moves. Recertification happens outside the dispatch path.
    # Known invalid/change markers defeat this mode immediately; unavailable
    # Notes gets a short cooldown, never a new certification timestamp.
    status = refresh_status(root)
    observed = status.get('observedAt')
    if isinstance(observed, (int,float)) and not isinstance(observed, bool) \
            and math.isfinite(observed) and 0 <= now()-observed < REFRESH_COOLDOWN_SECONDS:
        return 'cooldown'
    path = root/'certifier.lock'
    if path.is_symlink(): raise ValueError('Certifier lock must not be a symlink')
    fd = os.open(path, os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW, 0o600)
    try:
        try: fcntl.flock(fd, fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError: return 'already_running'
        # Recheck after winning the lock: another certifier may just have ended.
        status = refresh_status(root)
        observed = status.get('observedAt')
        if isinstance(observed, (int,float)) and not isinstance(observed, bool) \
                and math.isfinite(observed) and 0 <= now()-observed < REFRESH_COOLDOWN_SECONDS:
            return 'cooldown'
        popen([sys.executable, str(pathlib.Path(__file__).resolve()), '--background-refresh',
               '--root', str(root), '--lock-fd', str(fd)], stdin=subprocess.DEVNULL,
              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
              start_new_session=True, close_fds=True, pass_fds=(fd,))
        return 'started'
    finally:
        # The child inherits the same flock open-file description until it exits.
        os.close(fd)


def cached_if_valid(root, now=time.time, launch=start_background_refresh, live_refresh=refresh):
    try:
        p = verified_snapshot(root, now)
    except (ValueError, OSError):
        # Invalid, missing or expired snapshots cannot bypass live certification.
        result = live_refresh(root)
        return dict(result, mode='live_certified')
    try: background = launch(root, now=now)
    except (ValueError, OSError): background = 'launch_unavailable'
    # Recheck known-change marker after launch as well. Do not relabel cache use.
    if refresh_status(root).get('cacheBlocked') is True:
        raise ValueError('Policy changed before cached dispatch')
    return {**{k:p[k] for k in ['sourceSHA256','projectionSHA256','checkedAt']},
            'mode':'last_verified_snapshot', 'backgroundRefresh':background,
            'maximumAgeSeconds':CACHE_MAX_AGE_SECONDS}

def refresh_locked(ROOT, run_osa, now=time.time, trace=None, targeted=False):
    trace = {'sent': 0, 'swallowed': None} if trace is None else trace
    def ask(script, query):
        # Every Notes query, counted and named: a budget that runs out names
        # the query it could not send and any earlier swallowed Notes failure.
        try:
            answer = run_osa(script)
        except RefreshBudgetExhausted as error:
            error.os1_query = query
            error.os1_sent = trace['sent'] > 0
            error.os1_earlier = trace['swallowed']
            raise
        except BaseException:
            trace['sent'] += 1
            raise
        trace['sent'] += 1
        return answer
    active=ROOT/'active.json'
    if active.is_symlink(): raise ValueError('Policy pointer must not be a symlink')
    old=json.loads(active.read_text()) if active.exists() else {}
    if not isinstance(old, dict): raise ValueError('Invalid policy pointer')
    source = verified_cached_source(ROOT, old) if old else None
    script = cached_latest_script(old.get('sourceID'), old.get('sourceModified'))
    certified = False
    known_gone = False
    if targeted and script is not None and source is not None:
        # Exact ID lookup first: known note changes/deletion/permission failures
        # are surfaced before any global latest-note query. This is not enough
        # to certify that no newer note exists, so unchanged metadata still
        # proceeds to the latest-note selection below, off the dispatch path.
        try:
            metadata = ask(cached_note_metadata_script(old['sourceID'], old['sourceModified']),
                           'the known note metadata')
        except subprocess.CalledProcessError as error:
            stderr = error.stderr or ''
            if '(-1743)' in stderr:
                mark_status(ROOT, 'observed_change', now, blocked=True)
                raise
            if '(-1728)' not in stderr: raise
            # Build 449 review (2026-11-06): the certified identity no longer
            # resolves here (the note was deleted, the Notes store rebuilt, or
            # active.json came from another Mac whose local IDs differ). The
            # cache stays blocked and the current canonical note is selected
            # and captured below, as the release-gated fallback test requires;
            # stopping here left every later run refused with no repair.
            mark_status(ROOT, 'observed_change', now, blocked=True)
            known_gone = True
        else:
            if metadata == 'not_canonical':
                # Renamed out of the canonical name: blocked, then the current
                # canonical note (if any remains) is selected below. None left
                # stays fail-closed ('No canonical RCC engine note available').
                mark_status(ROOT, 'observed_change', now, blocked=True)
                known_gone = True
            elif latest_note(metadata) != (old['sourceID'], old['sourceModified']):
                mark_status(ROOT, 'observed_change', now, blocked=True)
    if not known_gone and script is not None and source is not None:
        try:
            returned = ask(script, 'the cached certification')
            # No deduplication, inferred type conversion, whitespace repair,
            # TTL or database proxy. Every promotion has a fresh Notes query.
            certified = isinstance(returned, str) and returned.splitlines() == [old['sourceID']]
        except (ValueError, OSError, subprocess.SubprocessError) as error:
            certified = False
            if notes_timeout(error) or (isinstance(error, subprocess.CalledProcessError) and '(-1743)' in (error.stderr or '')): raise
            if transient_notes_failure(error):
                trace['swallowed'] = swallowed_notes_failure(error, 'cached certification')
    if certified:
        note,modified=old['sourceID'],old['sourceModified']
    else:
        note,modified=latest_note(ask(INDEX_SCRIPT, 'the index query'))
    cached = old.get('sourceID')==note and old.get('sourceModified')==modified
    if old and not cached:
        mark_status(ROOT, 'observed_change', now, blocked=True)
    if cached:
        if source is None: source=verified_cached_source(ROOT, old)
        # A live predicate or complete index certified the same identity/time.
        # Nothing was captured; full capture below retains its second index.
    else:
        source=ask('with timeout of 20 seconds\n tell application "Notes" to get plaintext of note id "'+note+'"\nend timeout',
                   'the note capture')+'\n'
        # A concurrent edit/newer note must never be certified with the old timestamp.
        if latest_note(ask(INDEX_SCRIPT, 'the capture re-check index query')) != (note, modified):
            raise ValueError('Canonical note changed during capture; existing snapshot retained')
    if not 1000<len(source.encode())<=4_000_000 or 'REVAS' not in source: raise SystemExit('Invalid canonical note')
    # Exact, bounded extracts. Required anchors missing => no promotion. Original is
    # preserved in full, including patches outside the execution projection.
    anchors=['CORE OPERATION','PART 1 — RCC CORE LAWS','PART 22A — MEMORY RECALL / PROVENANCE HARD GATE',
             'PART 1C — RCC FOUNDATIONAL BOUNDARY THEORY','UNKNOWN STATE PRESERVATION /',
             'LOCAL FRAME PRIORITY /','STRATEGIC DECISION RANKING STABILITY /']
    # The core laws are sent whole, up to the next PART heading (bounded):
    # a 1700-character cut kept only laws 0-5 of the operational core.
    whole={'PART 1 — RCC CORE LAWS':9000}
    sections=[]
    for anchor in anchors:
        i=source.find(anchor)
        if i<0: raise SystemExit('Required policy anchor absent: '+anchor)
        following=re.search(r'\n=+[ \t]*\nPART \d', source[i+len(anchor):i+whole[anchor]]) if anchor in whole else None
        if following:
            fragment=source[i:i+len(anchor)+following.start()].rstrip()
        else:
            # End at a complete line, explicitly identifying a section excerpt.
            fragment=source[i:i+1700].rsplit('\n',1)[0]
        line=source[:i].count("\n")+1
        sections.append('[EXACT SOURCE EXCERPT: '+anchor+"; source line "+str(line)+']\n'+fragment)
    projection='\n\n'.join(sections)
    routing='''Routing adapter derived from the owner governance policy:
    Preserve the current objective and explicit provider preference; history is evidence, not a new command.
    Choose only a currently available model/effort/capability tuple. Architecture, diagnosis and verification
    require sufficient capability; routine implementation may use a cheaper capable route. Minimize total
    expected work including retries, not just a single-call token count. Respect capacity and route to a
    usable alternative on pre-dispatch unavailability. Never replay uncertain external effects blindly.
    Use actual token usage when returned; label estimates and missing quota/cost values. No invented
    savings or completion rates. OS1 delegates execution; backend permissions remain authoritative.'''
    digest=sha(source)
    record=dict(schema=1,sourceSHA256=digest,sourceFile=digest+'.txt',projectionSHA256=sha(routing+'\n'+projection),
     projection=projection,sourceID=note,sourceModified=modified,checkedAt=now(),routing=routing)
    same=cached and all(old.get(k)==record[k] for k in record if k!='checkedAt')
    try: age=record['checkedAt']-float(old.get('checkedAt'))
    except (TypeError, ValueError): age=-1
    if same and 0<=age<RECERTIFY_SECONDS:
        return {k:old[k] for k in ['sourceSHA256','projectionSHA256','checkedAt']}
    if not cached: write(ROOT, digest+'.txt',source)
    write(ROOT, 'active.json',json.dumps(record,ensure_ascii=False,indent=2)+'\n')
    return {k:record[k] for k in ['sourceSHA256','projectionSHA256','checkedAt']}

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--cached-if-valid', action='store_true')
    mode.add_argument('--background-refresh', action='store_true')
    parser.add_argument('--root', type=pathlib.Path, default=pathlib.Path.home()/'.os1/owner-policy')
    parser.add_argument('--lock-fd', type=int)
    args = parser.parse_args()
    try:
        if args.background_refresh:
            # Only the exact inherited certifier lock may authorize this worker.
            if args.lock_fd is None: raise ValueError('Background certifier lock missing')
            actual=os.fstat(args.lock_fd); expected=(args.root/'certifier.lock').stat()
            if (actual.st_dev,actual.st_ino)!=(expected.st_dev,expected.st_ino):
                raise ValueError('Background certifier lock mismatch')
            fcntl.flock(args.lock_fd, fcntl.LOCK_EX|fcntl.LOCK_NB)
        result = cached_if_valid(args.root) if args.cached_if_valid else refresh(args.root)
        print(json.dumps(result))
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(failure_message(error, getattr(error, 'os1_retried', False)))
