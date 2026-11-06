#!/usr/bin/env python3
"""Deterministic source-acquisition regressions. No Notes, network, or model calls."""
import importlib.util, json, pathlib, re, subprocess, tempfile, unittest
spec=importlib.util.spec_from_file_location('policy_sync', pathlib.Path(__file__).with_name('sync-owner-policy.py'))
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
ANCHORS=['CORE OPERATION','PART 1 — RCC CORE LAWS','PART 22A — MEMORY RECALL / PROVENANCE HARD GATE',
         'PART 1C — RCC FOUNDATIONAL BOUNDARY THEORY','UNKNOWN STATE PRESERVATION /',
         'LOCAL FRAME PRIORITY /','STRATEGIC DECISION RANKING STABILITY /']
SOURCE='REVAS\n'+'\n'.join(a+'\n'+('fixture rule\n'*155) for a in ANCHORS)
INDEX='x-coredata://fixture/ICNote/p1\t100'
FAST_ID='x-coredata://00000000-0000-0000-0000-000000000001/ICNote/p1'
OTHER_ID='x-coredata://00000000-0000-0000-0000-000000000002/ICNote/p2'
FAST_INDEX=FAST_ID+'\t100'
class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.root=pathlib.Path(self.tmp.name)/'policy'
    def tearDown(self): self.tmp.cleanup()
    def capture(self, indexes=None, source=SOURCE, now=None):
        answers=iter(indexes or [INDEX,INDEX]); self.exports=0; self.index_reads=0
        def call(script):
            if script==m.INDEX_SCRIPT: self.index_reads+=1; return next(answers)
            self.exports+=1; return source
        return m.refresh(self.root,call,now or m.time.time)
    def test_roundtrip_and_cache(self):
        result=self.capture(); raw=(self.root/'active.json').read_bytes()
        record=json.loads(raw); self.assertEqual(result['sourceSHA256'],m.sha(SOURCE+'\n'))
        self.assertEqual(record['projectionSHA256'],m.sha(record['routing']+'\n'+record['projection']))
        self.capture(); self.assertEqual(self.exports,0)
        self.assertEqual((self.root/record['sourceFile']).stat().st_mode & 0o777,0o600)
    def test_changed_during_export_preserves_pointer(self):
        self.capture(); before=(self.root/'active.json').read_bytes()
        with self.assertRaises(ValueError): self.capture([INDEX.replace('100','101'), INDEX.replace('100','102')])
        self.assertEqual(before,(self.root/'active.json').read_bytes())
    def test_cache_hit_is_one_read_and_no_write(self):
        self.capture(); p=self.root/'active.json'; before=p.read_bytes(); stamp=p.stat().st_mtime_ns
        record=json.loads(before); source=self.root/record['sourceFile']; source_stamp=source.stat().st_mtime_ns
        result=self.capture([INDEX])
        self.assertEqual((self.index_reads,self.exports),(1,0))
        self.assertEqual((p.read_bytes(),p.stat().st_mtime_ns,source.stat().st_mtime_ns),(before,stamp,source_stamp))
        self.assertEqual(result['sourceSHA256'],record['sourceSHA256'])
    def test_stale_certification_is_renewed_without_recapture(self):
        self.capture(); record=json.loads((self.root/'active.json').read_text())
        later=record['checkedAt']+m.RECERTIFY_SECONDS+5
        self.capture([INDEX], now=lambda: later)
        renewed=json.loads((self.root/'active.json').read_text())
        self.assertEqual((self.exports,renewed['checkedAt'],renewed['sourceSHA256']),(0,later,record['sourceSHA256']))
    def test_newer_note_on_index_forces_capture(self):
        self.capture(); newer=INDEX.replace('100','101')
        self.capture([newer,newer],SOURCE+'added rule\n')
        record=json.loads((self.root/'active.json').read_text())
        self.assertEqual((self.exports,record['sourceModified'],record['sourceSHA256']),(1,'101',m.sha(SOURCE+'added rule\n'+'\n')))
    def test_newer_note_during_capture_preserves_pointer(self):
        self.capture(); before=(self.root/'active.json').read_bytes()
        newer=INDEX.replace('100','101')
        with self.assertRaises(ValueError): self.capture([newer, newer+'\nx-coredata://other\t102'])
        self.assertEqual(before,(self.root/'active.json').read_bytes())
    def test_core_laws_are_sent_whole(self):
        laws='\n'.join(f'{n}. law {n} text' for n in range(300))
        bar='='*60
        source=SOURCE.replace('PART 1 — RCC CORE LAWS\n', 'PART 1 — RCC CORE LAWS\n'+laws+'\n\n'+bar+'\nPART 2 — NEXT\n'+bar+'\n',1)
        self.capture(source=source)
        projection=json.loads((self.root/'active.json').read_text())['projection']
        self.assertIn('299. law 299 text', projection)
        self.assertNotIn('PART 2 — NEXT', projection)
        self.assertEqual(projection.count('[EXACT SOURCE EXCERPT'), len(ANCHORS))
    def test_latest_selection(self):
        self.assertEqual(m.latest_note(INDEX+'\nx-coredata://older\t99'),tuple(INDEX.split('\t')))
    def test_applescript_scientific_time(self):
        self.assertEqual(m.latest_note(INDEX.replace("100","1.00E+2")),tuple(INDEX.split("\t")))
    def test_tie_rejected(self):
        with self.assertRaises(ValueError): m.latest_note(INDEX+'\nx-coredata://other\t100')
    def test_invalid_identity(self):
        for value in ['', 'bad\t100','x-coredata://bad"\t100', 'x-coredata://bad\\path\t100', 'x-coredata://ok\tNaN']:
            with self.assertRaises(ValueError): m.latest_note(value)
    def test_cached_path_rejected(self):
        self.capture(); p=self.root/'active.json'; record=json.loads(p.read_text());record['sourceFile']='../outside'
        p.write_text(json.dumps(record));before=p.read_bytes()
        with self.assertRaises(ValueError): self.capture()
        self.assertEqual(p.read_bytes(),before)
    def test_cached_source_tamper(self):
        self.capture(); record=json.loads((self.root/'active.json').read_text())
        (self.root/record['sourceFile']).write_text('tampered')
        with self.assertRaises(ValueError): self.capture()
    def test_cached_symlink(self):
        self.capture();record=json.loads((self.root/'active.json').read_text());p=self.root/record['sourceFile']
        other=self.root/'original';p.rename(other);p.symlink_to(other)
        with self.assertRaises(ValueError): self.capture()
    def test_missing_anchor_preserves_pointer(self):
        self.capture();before=(self.root/'active.json').read_bytes()
        with self.assertRaises(SystemExit): self.capture([INDEX.replace('100','101')]*2, SOURCE.replace(ANCHORS[-1],'REMOVED'))
        self.assertEqual(before,(self.root/'active.json').read_bytes())
    def test_transport_failure_preserves_pointer(self):
        self.capture(); before=(self.root/'active.json').read_bytes()
        def fail(_): raise OSError('transport unavailable')
        with self.assertRaises(OSError): m.refresh(self.root,fail)
        self.assertEqual(before,(self.root/'active.json').read_bytes())
    def test_no_locale_date_literal(self):
        self.assertNotIn('date "Thursday',m.INDEX_SCRIPT)
    def seed_fast(self): self.capture([FAST_INDEX,FAST_INDEX])
    def fast_refresh(self, returned=FAST_ID, indexes=None, error=None, now=None):
        record=json.loads((self.root/'active.json').read_text())
        predicate=m.cached_latest_script(record['sourceID'],record['sourceModified'])
        answers=iter(indexes or [FAST_INDEX]);self.fast_reads=0;self.index_reads=0;self.exports=0
        def call(script):
            if script==m.INDEX_SCRIPT:self.index_reads+=1;return next(answers)
            if script==predicate:
                self.fast_reads+=1
                if error is not None:raise error
                return returned
            self.exports+=1;return SOURCE
        return m.refresh(self.root,call,now or m.time.time)
    def test_fast_cached_one_fresh_query_no_write(self):
        self.seed_fast();p=self.root/'active.json';before=p.read_bytes();stamp=p.stat().st_mtime_ns
        self.fast_refresh()
        self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,0,0))
        self.assertEqual((p.read_bytes(),p.stat().st_mtime_ns),(before,stamp))
    def test_fast_non_singleton_and_malformed_fallback(self):
        self.seed_fast()
        for returned in ['', '\n', 'bad', FAST_ID+'\n'+OTHER_ID, FAST_ID+'\n'+FAST_ID,
                         ' '+FAST_ID, None, [], {}, FAST_ID+'\n\n']:
            self.fast_refresh(returned)
            self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,1,0))
    def test_fast_unsupported_and_error_fallback(self):
        self.seed_fast()
        for error in [OSError('unavailable'),ValueError('unsupported'),
                      subprocess.CalledProcessError(1,'osascript')]:
            self.fast_refresh(error=error)
            self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,1,0))
    def test_timeout_does_not_fall_through_to_index_or_retry(self):
        for error in [APPLE_EVENT_TIMEOUT, subprocess.TimeoutExpired('osascript',20)]:
            self.seed_fast(); before=(self.root/'active.json').read_bytes()
            with self.assertRaises(type(error)): self.fast_refresh(error=error)
            self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,0,0))
            self.assertEqual((self.root/'active.json').read_bytes(),before)
            status=json.loads((self.root/'refresh-status.json').read_text())
            self.assertEqual(status['outcome'],'unavailable')
            self.assertFalse(status['cacheBlocked'])

    def test_fast_changed_time_full_capture_recheck(self):
        self.seed_fast();newer=FAST_ID+'\t101'
        self.fast_refresh('',[newer,newer])
        self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,2,1))
        self.assertEqual(json.loads((self.root/'active.json').read_text())['sourceModified'],'101')
    def test_fast_deleted_renamed_and_changed_id_fallback(self):
        for returned in ['', OTHER_ID]:
            self.seed_fast();replacement=OTHER_ID+'\t99'
            self.fast_refresh(returned,[replacement,replacement])
            self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,2,1))
            self.assertEqual(json.loads((self.root/'active.json').read_text())['sourceID'],OTHER_ID)
    # Build 449 review (2026-11-06): production always takes the targeted
    # exact-ID lookup first (refresh with the real transport). Its fallback is
    # gated here on a fake osascript, the same way the legacy path is above.
    def targeted_refresh(self, metadata, indexes, source=SOURCE, now=None):
        record=json.loads((self.root/'active.json').read_text())
        lookup=m.cached_note_metadata_script(record['sourceID'],record['sourceModified'])
        answers=iter(indexes);self.metadata_reads=0;self.index_reads=0;self.exports=0
        def call(script):
            if script==lookup:
                self.metadata_reads+=1
                if isinstance(metadata,BaseException):raise metadata
                return metadata
            if script==m.INDEX_SCRIPT:self.index_reads+=1;return next(answers)
            if 'plaintext' in script:self.exports+=1;return source
            self.fail('unexpected Notes query on the targeted path')
        return m.refresh(self.root,call,now or m.time.time,targeted=True)
    def test_targeted_deleted_renamed_and_changed_id_fallback(self):
        # Deleted, rebuilt store, or active.json from another Mac (-1728), or
        # renamed out of the canonical name: the current canonical note is
        # captured and certified, and that certification clears the block.
        for metadata in [NOTE_GONE,'not_canonical']:
            self.seed_fast();replacement=OTHER_ID+'\t99'
            self.targeted_refresh(metadata,[replacement,replacement])
            self.assertEqual((self.metadata_reads,self.index_reads,self.exports),(1,2,1))
            self.assertEqual(json.loads((self.root/'active.json').read_text())['sourceID'],OTHER_ID)
            self.assertFalse(m.refresh_status(self.root)['cacheBlocked'])
    def test_targeted_same_policy_under_another_identity_keeps_digest(self):
        self.seed_fast();before=json.loads((self.root/'active.json').read_text())
        moved=OTHER_ID+'\t100'
        self.targeted_refresh(NOTE_GONE,[moved,moved])
        after=json.loads((self.root/'active.json').read_text())
        self.assertEqual((after['sourceID'],after['sourceSHA256']),(OTHER_ID,before['sourceSHA256']))
    def test_targeted_no_canonical_note_left_stays_blocked(self):
        self.seed_fast();p=self.root/'active.json';before=p.read_bytes()
        with self.assertRaisesRegex(ValueError,'No canonical'):self.targeted_refresh('not_canonical',[''])
        self.assertEqual((self.metadata_reads,self.index_reads,self.exports,p.read_bytes()),(1,1,0,before))
        self.assertTrue(m.refresh_status(self.root)['cacheBlocked'])
    def test_targeted_permission_denial_blocks_without_index(self):
        self.seed_fast();p=self.root/'active.json';before=p.read_bytes()
        with self.assertRaises(subprocess.CalledProcessError):self.targeted_refresh(AUTOMATION_DENIED,[])
        self.assertEqual((self.metadata_reads,self.index_reads,p.read_bytes()),(1,0,before))
        self.assertTrue(m.refresh_status(self.root)['cacheBlocked'])
    def test_fast_new_note_tie_preserves_pointer(self):
        self.seed_fast();p=self.root/'active.json';before=p.read_bytes()
        with self.assertRaises(ValueError):self.fast_refresh(FAST_ID+'\n'+OTHER_ID,[FAST_INDEX+'\n'+OTHER_ID+'\t100'])
        self.assertEqual(p.read_bytes(),before)
    def test_fast_capture_race_keeps_full_second_index(self):
        self.seed_fast();p=self.root/'active.json';before=p.read_bytes()
        with self.assertRaises(ValueError):self.fast_refresh('',[FAST_ID+'\t101',FAST_ID+'\t102'])
        self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,2,1))
        self.assertEqual(p.read_bytes(),before)
    def test_fast_recertify_keeps_original_without_export(self):
        self.seed_fast();old=json.loads((self.root/'active.json').read_text());later=old['checkedAt']+m.RECERTIFY_SECONDS+1
        self.fast_refresh(now=lambda:later)
        new=json.loads((self.root/'active.json').read_text())
        self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,0,0))
        self.assertEqual((new['checkedAt'],new['sourceSHA256']),(later,old['sourceSHA256']))
    def test_fast_clock_and_identity_grammar_fail_closed(self):
        for note in [FAST_ID+'"', FAST_ID+'\\', FAST_ID+'\n', 'x-coredata://fixture/ICNote/p1',None,[]]:
            self.assertIsNone(m.cached_latest_script(note,'100'))
        for stamp in ['NaN','1e2','100.5','-1','+100','0100','9'*30,None,100,float('inf')]:
            self.assertIsNone(m.cached_latest_script(FAST_ID,stamp))
        script=m.cached_latest_script(FAST_ID,'100')
        self.assertIn('set lowerDate to epoch + 100',script)
        self.assertIn('set upperDate to lowerDate + 1',script)
        self.assertNotIn('date "',script)
    def test_fast_source_integrity_precedes_query(self):
        self.seed_fast();record=json.loads((self.root/'active.json').read_text())
        (self.root/record['sourceFile']).write_text('tampered')
        calls=[]
        with self.assertRaises(ValueError):m.refresh(self.root,lambda s:calls.append(s))
        self.assertEqual(calls,[])
    def test_fast_floor_half_second_semantics_match_original(self):
        self.seed_fast()
        # Current native metadata evidence includes .999541 -> floor, not
        # nearest-rounding. Model that same known whole-second cache contract.
        def selected(notes):
            return [note for note,date in notes if (note==FAST_ID and 100<=date<101) or (note!=FAST_ID and date>=100)]
        notes=[(FAST_ID,100.999541),(OTHER_ID,99.999541)]
        self.assertEqual(selected(notes),[FAST_ID])
        self.assertEqual(m.latest_note('\n'.join(note+'\t'+str(int(date)) for note,date in notes)),(FAST_ID,'100'))
        self.fast_refresh('\n'.join(selected(notes)))
        self.assertEqual((self.fast_reads,self.index_reads,self.exports),(1,0,0))
        tied=[(FAST_ID,100.025636),(OTHER_ID,100.999541)]
        self.assertEqual(selected(tied),[FAST_ID,OTHER_ID])
        with self.assertRaises(ValueError):m.latest_note('\n'.join(note+'\t'+str(int(date)) for note,date in tied))
    # A disconnected/not-running transport may retry once. A timeout must
    # never send another immediate query to a potentially still-busy Notes app;
    # integrity and permission failures remain fail-closed.
    def notes(self, answers, source=SOURCE):
        self.sleeps=[]; self.reports=[]; self.index_reads=0; self.exports=0; queue=iter(answers)
        def call(script):
            if script==m.INDEX_SCRIPT:
                self.index_reads+=1; answer=next(queue)
                if isinstance(answer, BaseException): raise answer
                return answer
            self.exports+=1; return source
        return call
    def retrying_refresh(self, answers, source=SOURCE, clock=None):
        def sleep(seconds):
            # The wait happens outside the refresh lock: another OS-1 run can refresh meanwhile.
            with open(self.root/'sync.lock','a') as other:
                m.fcntl.flock(other, m.fcntl.LOCK_EX|m.fcntl.LOCK_NB); m.fcntl.flock(other, m.fcntl.LOCK_UN)
            self.sleeps.append(seconds)
        return m.refresh(self.root, self.notes(answers, source), m.time.time, sleep=sleep,
                         clock=clock or (lambda: 0.0), report=self.reports.append)
    def test_transient_notes_failure_retries_once_then_certifies(self):
        for error in [NOT_RUNNING, CONNECTION_INVALID]:
            self.capture(); record=json.loads((self.root/'active.json').read_text())
            result=self.retrying_refresh([error, INDEX])
            self.assertEqual((self.sleeps, self.index_reads, self.exports), ([15], 2, 0))
            self.assertEqual(result['sourceSHA256'], record['sourceSHA256'])
            self.assertEqual(len(self.reports), 1)
            self.assertIn('retrying once', self.reports[0])
    def test_transient_failure_before_first_capture_retries(self):
        result=self.retrying_refresh([NOT_RUNNING, INDEX, INDEX])
        self.assertEqual((self.sleeps, self.index_reads, self.exports), ([15], 3, 1))
        self.assertEqual(result['sourceSHA256'], m.sha(SOURCE+'\n'))
    def test_integrity_failure_is_never_retried(self):
        self.capture(); p=self.root/'active.json'; before=p.read_bytes()
        newer=INDEX.replace('100','101')
        cases=[([INDEX+'\nx-coredata://other\t100'], ValueError),                  # tie
               ([newer, INDEX.replace('100','102')], ValueError),                   # note changed during capture
               ([AUTOMATION_DENIED], subprocess.CalledProcessError),                # permission, not transient
               ([INDEX_CHANGED_DURING_READ], subprocess.CalledProcessError)]        # bulk-read race
        for answers, error in cases:
            with self.assertRaises(error): self.retrying_refresh(answers)
            self.assertEqual((self.sleeps, p.read_bytes()), ([], before))
        with self.assertRaises(SystemExit):
            self.retrying_refresh([newer, newer], SOURCE.replace(ANCHORS[-1], 'REMOVED'))
        self.assertEqual((self.sleeps, p.read_bytes()), ([], before))
        record=json.loads(before); (self.root/record['sourceFile']).write_text('tampered')
        with self.assertRaises(ValueError): self.retrying_refresh([APPLE_EVENT_TIMEOUT, INDEX])
        self.assertEqual((self.sleeps, self.index_reads, p.read_bytes()), ([], 0, before))
    def test_second_transient_failure_fails_closed(self):
        self.capture(); p=self.root/'active.json'; before=p.read_bytes()
        with self.assertRaises(subprocess.CalledProcessError):
            self.retrying_refresh([NOT_RUNNING, CONNECTION_INVALID, INDEX])
        self.assertEqual((self.sleeps, self.index_reads, p.read_bytes()), ([15], 2, before))
        with self.assertRaises(subprocess.TimeoutExpired) as raised:
            self.retrying_refresh([subprocess.TimeoutExpired('osascript', 20), APPLE_EVENT_TIMEOUT, INDEX])
        self.assertNotIn('retried once', m.failure_message(raised.exception, raised.exception.os1_retried))
        self.assertEqual((self.sleeps, self.index_reads, p.read_bytes()), ([], 1, before))
    def test_retry_stays_inside_the_refresh_budget(self):
        self.capture(); p=self.root/'active.json'; before=p.read_bytes()
        ticks=[0.0, m.REFRESH_BUDGET_SECONDS-m.RETRY_DELAY_SECONDS-m.OSA_TIMEOUT_SECONDS+1]
        clock=lambda: ticks.pop(0) if len(ticks)>1 else ticks[0]
        with self.assertRaises(subprocess.CalledProcessError): self.retrying_refresh([APPLE_EVENT_TIMEOUT, INDEX], clock=clock)
        self.assertEqual((self.sleeps, p.read_bytes()), ([], before))
        # The Swift caller outlasts the helper's own hard limit, so the helper decides.
        swift=(pathlib.Path(__file__).resolve().parent.parent/'Sources/OS1Context/OwnerPolicy.swift').read_text()
        caller=int(re.search(r'helperTimeoutSeconds = (\d+)', swift).group(1))
        self.assertGreaterEqual(caller, m.REFRESH_BUDGET_SECONDS+10)
    def test_each_notes_query_is_capped_by_the_remaining_budget(self):
        seen=[]
        def run(text, timeout): seen.append(timeout); return 'ok'
        self.assertEqual(m.bounded_osa(100.0, lambda: 90.0, run)('script'), 'ok')
        self.assertEqual(m.bounded_osa(100.0, lambda: 10.0, run)('script'), 'ok')
        self.assertEqual(seen, [10.0, m.OSA_TIMEOUT_SECONDS])
        # An exhausted budget sends no query at all: its own cause, not a Notes timeout.
        with self.assertRaises(m.RefreshBudgetExhausted): m.bounded_osa(100.0, lambda: 99.5, run)('script')
        self.assertEqual(len(seen), 2)
        self.assertFalse(m.transient_notes_failure(m.RefreshBudgetExhausted()))
    def test_exhausted_budget_is_named_and_never_retried(self):
        # 2026-10-05 review: after one transient failure and the 15 s retry
        # wait, the budget ran out before the next query, and the helper said
        # 'Notes did not answer within 0 s' although no query was sent.
        now=[0.0]; calls=[]; sleeps=[]
        def run(text, timeout):
            calls.append(timeout)
            raise NOT_RUNNING
        def sleep(seconds):
            sleeps.append(seconds); now[0]=m.REFRESH_BUDGET_SECONDS   # the retry wait used up the budget
        with self.assertRaises(m.RefreshBudgetExhausted) as raised:
            m.refresh(self.root, m.bounded_osa(m.REFRESH_BUDGET_SECONDS, lambda: now[0], run), m.time.time,
                      sleep=sleep, clock=lambda: now[0], report=lambda line: None)
        self.assertEqual((len(calls), sleeps, raised.exception.os1_retried), (1, [15], True))
        message=m.failure_message(raised.exception, raised.exception.os1_retried)
        # The first attempt did query Notes: the cause names the query the
        # budget could not send, never 'before querying Notes'.
        self.assertTrue(message.startswith('RefreshBudgetExhausted: refresh time budget exhausted before the index query'), message)
        self.assertNotIn('did not answer', message); self.assertIn('retried once', message)
        # A refresh whose budget went to a long sync.lock wait never queried Notes either.
        now[0]=0.0; calls.clear()
        def late_clock():
            return now[0]
        deadline=m.REFRESH_BUDGET_SECONDS; now[0]=deadline-0.5
        with self.assertRaises(m.RefreshBudgetExhausted) as raised:
            m.refresh(self.root, m.bounded_osa(deadline, late_clock, run), m.time.time,
                      sleep=sleep, clock=late_clock, report=lambda line: None)
        self.assertEqual((calls, raised.exception.os1_retried), ([], False))
        self.assertNotIn('retried', m.failure_message(raised.exception, False))
    def test_exhausted_budget_names_the_swallowed_notes_timeout(self):
        # 2026-10-05 review, reproduced with the module's own refresh and
        # bounded_osa on a simulated clock: a cached snapshot exists; the
        # first attempt's cached certification has a reconnect failure (swallowed), INDEX
        # answers slowly with a newer note, the capture disconnects (retried);
        # after the 15 s wait the certification disconnects again (swallowed)
        # and INDEX has 0.5 s left. Notes was queried four times; the cause
        # must name the actual Notes disconnect, not say nothing was queried.
        self.capture([FAST_INDEX, FAST_INDEX])
        p=self.root/'active.json'; before=p.read_bytes()
        record=json.loads(before)
        self.assertIsNotNone(m.cached_latest_script(record['sourceID'], record['sourceModified']))
        now=[0.0]; log=[]; index_calls=[0]
        newer=FAST_INDEX.replace('100','101')
        def notes(text, timeout):
            if text==m.INDEX_SCRIPT:
                index_calls[0]+=1
                if index_calls[0]==1:
                    now[0]+=19.5; log.append('index'); return newer
            now[0]+=timeout; log.append('capture' if 'plaintext' in text else 'cached-certification')
            raise CONNECTION_INVALID
        def sleep(seconds): now[0]+=seconds
        clock=lambda: now[0]
        with self.assertRaises(m.RefreshBudgetExhausted) as raised:
            m.refresh(self.root, m.bounded_osa(m.REFRESH_BUDGET_SECONDS, clock, notes), m.time.time,
                      sleep=sleep, clock=clock, report=lambda line: None)
        self.assertEqual(log, ['cached-certification', 'index', 'capture', 'cached-certification'])
        self.assertTrue(raised.exception.os1_retried)
        message=m.failure_message(raised.exception, raised.exception.os1_retried)
        self.assertTrue(message.startswith('RefreshBudgetExhausted: Notes query failed with osascript error -609 (cached certification); '
                                           'refresh time budget then exhausted before the index query'), message)
        self.assertNotIn('before querying Notes', message); self.assertIn('retried once', message)
        self.assertEqual(p.read_bytes(), before)
        # A refused (not timed-out) transient query keeps its osascript code.
        refused=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='', stderr='execution error: Notes got an error: AppleEvent timed out. (-1712)\n')
        self.assertEqual(m.swallowed_notes_failure(refused, 'cached certification'),
                         'Notes query failed with osascript error -1712 (cached certification)')
    def test_osascript_cause_and_code_come_first(self):
        # A note-id-bearing osascript error is longer than the 159-character
        # line the Swift caller records; the code must survive that cut.
        quoted='42:107: execution error: Notes got an error: Can’t get note id "x-coredata://8E1C4F2A-1B3C-4D5E-8F90-123456789ABC/ICNote/p1880". (-1728)'
        gone=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='', stderr=quoted+'\n')
        message=m.failure_message(gone, retried=True)
        self.assertGreater(len(message), 159)
        self.assertTrue(message.startswith('osascript error -1728 (exit 1): '), message)
        self.assertIn('-1728', message[:159]); self.assertIn('retried once', message)
        # The retry notice leads with the cause too.
        timeout=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
            stderr=quoted.replace('Can’t get note id', 'AppleEvent timed out while reading note id').replace('(-1728)', '(-1712)')+'\n')
        self.retrying_refresh([NOT_RUNNING, INDEX, INDEX])
        self.assertEqual(len(self.reports), 1)
        self.assertTrue(self.reports[0].startswith('osascript error -600 (exit 1): '), self.reports[0])
        self.assertIn('retrying once', self.reports[0])
        # A stderr line far longer than the bound keeps its end, where the code is.
        flood=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='', stderr='x'*900+' (-1743)\n')
        self.assertTrue(m.failure_message(flood, retried=False).startswith('osascript error -1743 (exit 1): ...'))
    def test_failure_message_names_the_cause_without_policy_text(self):
        message=m.failure_message(APPLE_EVENT_TIMEOUT, retried=True)
        self.assertIn('AppleEvent timed out. (-1712)', message); self.assertIn('retried once', message)
        self.assertIn('existing snapshot retained', message)
        long=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output=SOURCE, stderr='x'*5000+'\n'+SOURCE[:3000])
        for error in [long, ValueError('Canonical note tie requires resolution'), OSError(2, 'No such file'),
                      subprocess.TimeoutExpired('osascript', 20)]:
            text=m.failure_message(error, retried=False)
            self.assertLessEqual(len(text), 400); self.assertNotIn('\n', text)
            self.assertNotIn('fixture rule', text); self.assertNotIn('retried once', text)
        self.assertIn('Canonical note tie requires resolution', m.failure_message(ValueError('Canonical note tie requires resolution'), retried=False))
APPLE_EVENT_TIMEOUT=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='35:120: execution error: Notes got an error: AppleEvent timed out. (-1712)\n')
NOT_RUNNING=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='execution error: Notes got an error: Application isn’t running. (-600)\n')
CONNECTION_INVALID=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='execution error: Notes got an error: Connection is invalid. (-609)\n')
AUTOMATION_DENIED=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='execution error: Not authorized to send Apple events to Notes. (-1743)\n')
INDEX_CHANGED_DURING_READ=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='execution error: Canonical index changed during bulk read (-2700)\n')
NOTE_GONE=subprocess.CalledProcessError(1, ['/usr/bin/osascript'], output='',
    stderr='execution error: Notes got an error: Can’t get note id "x-coredata://00000000-0000-0000-0000-000000000001/ICNote/p1". (-1728)\n')
if __name__=='__main__': unittest.main()
