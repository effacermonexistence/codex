#!/usr/bin/env python3
"""Last-certified dispatch / detached recertification. Synthetic private state only.
No real Notes, credentials, network, provider calls, or app/process changes.
"""
import importlib.util, json, os, pathlib, subprocess, sys, tempfile, unittest
HERE=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('policy_sync_cache',HERE/'sync-owner-policy.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
fixture=importlib.util.spec_from_file_location('policy_sync_fixture',HERE/'test-owner-policy-sync.py')
f=importlib.util.module_from_spec(fixture);fixture.loader.exec_module(f)
NOW=10_000_000.0
class CacheTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.root=pathlib.Path(self.tmp.name)/'policy'
        self.seed()
    def tearDown(self):self.tmp.cleanup()
    def seed(self):
        m.refresh(self.root,lambda script:f.FAST_INDEX if script==m.INDEX_SCRIPT else f.SOURCE,now=lambda:NOW)
    def result(self,**kwargs):
        return m.cached_if_valid(self.root,now=lambda:NOW+120,launch=lambda *a,**k:'fixture',**kwargs)
    def test_dispatch_uses_verified_cache_without_live_query_or_new_checked_at(self):
        before=(self.root/'active.json').read_bytes()
        result=self.result(live_refresh=lambda root:self.fail('must not contact Notes'))
        self.assertEqual(result['mode'],'last_verified_snapshot')
        self.assertEqual(result['checkedAt'],NOW)
        self.assertEqual(result['maximumAgeSeconds'],86400)
        self.assertEqual((self.root/'active.json').read_bytes(),before)
    def test_expired_cache_requires_live_refresh_never_silent_fallback(self):
        p=self.root/'active.json';d=json.loads(p.read_text());d['checkedAt']=NOW-86401;p.write_text(json.dumps(d))
        with self.assertRaisesRegex(OSError,'live unavailable'):
            self.result(live_refresh=lambda root:(_ for _ in ()).throw(OSError('live unavailable')))
    def test_future_nonfinite_boolean_timestamp_rejected(self):
        p=self.root/'active.json';before=p.read_bytes()
        for at in [NOW+181,float('nan'),float('inf'),True,None]:
            d=json.loads(before);d['checkedAt']=at;p.write_text(json.dumps(d))
            with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        p.write_bytes(before)
    def test_source_tamper_and_projection_tamper_refuse_cache(self):
        p=self.root/'active.json';d=json.loads(p.read_text());source=self.root/d['sourceFile'];raw=source.read_bytes()
        source.write_text('tamper')
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        source.write_bytes(raw);d['projection']+='tamper';p.write_text(json.dumps(d))
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
    def test_insecure_root_and_symlink_pointer_rejected(self):
        os.chmod(self.root,0o755)
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        os.chmod(self.root,0o700)
        p=self.root/'active.json';target=self.root/'saved.json';p.rename(target);p.symlink_to(target)
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
    def test_known_change_blocks_cache_even_if_later_transport_fails(self):
        m.mark_status(self.root,'observed_change',lambda:NOW+60,blocked=True)
        m.mark_status(self.root,'unavailable',lambda:NOW+61)
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        self.assertTrue(m.refresh_status(self.root)['cacheBlocked'])
        self.seed()
        self.assertFalse(m.refresh_status(self.root)['cacheBlocked'])
    def test_transport_unavailability_keeps_cached_version_but_never_recertifies(self):
        m.mark_status(self.root,'unavailable',lambda:NOW+100)
        result=self.result(live_refresh=lambda root:self.fail('cache is still valid'))
        self.assertEqual(result['checkedAt'],NOW)
        self.assertFalse(m.refresh_status(self.root)['cacheBlocked'])
    def test_marker_schema_types_permissions_and_corruption_rejected(self):
        p=self.root/'refresh-status.json';before=p.read_bytes()
        original=json.loads(before)
        for key,value in [('schema',True),('schema',2),('cacheBlocked','false'),('cacheBlocked',0),
                          ('outcome','unrecognized'),('observedAt',False),('observedAt',-1)]:
            d=dict(original);d[key]=value;p.write_text(json.dumps(d))
            with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        p.write_text('broken')
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        p.write_bytes(before);os.chmod(p,0o644)
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        os.chmod(p,0o600);target=self.root/'saved-status';p.rename(target);p.symlink_to(target)
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)

    def test_missing_snapshot_requires_live_certification(self):
        (self.root/'active.json').unlink();calls=[]
        result=self.result(live_refresh=lambda root:calls.append(root) or {'checkedAt':NOW+120})
        self.assertEqual((calls,result['mode']),([self.root],'live_certified'))
    def test_background_cooldown_does_not_launch(self):
        calls=[]
        self.assertEqual(m.start_background_refresh(self.root,now=lambda:NOW+1,
            popen=lambda *a,**kw:calls.append(a)),'cooldown')
        self.assertEqual(calls,[])
    def test_exactly_one_background_child_across_contending_dispatches(self):
        children=[];args=[]
        def spawn(argv,**kwargs):
            args.append(argv)
            child=subprocess.Popen([sys.executable,'-c','import time;time.sleep(.5)'],**kwargs)
            children.append(child);return child
        try:
            self.assertEqual(m.start_background_refresh(self.root,now=lambda:NOW+120,popen=spawn),'started')
            self.assertEqual(m.start_background_refresh(self.root,now=lambda:NOW+120,popen=spawn),'already_running')
            self.assertEqual(len(children),1)
            self.assertIn('--background-refresh',args[0])
            self.assertIn('--lock-fd',args[0])
        finally:
            for child in children:child.wait(timeout=5)
    def test_busy_sync_lock_is_bounded_and_sends_no_query(self):
        # Build 449 review (2026-11-06): a concurrent certifier is waited for
        # (bounded, leaving one query's time inside the budget), not failed
        # after 1 s; nothing is sent to Notes while waiting.
        calls=[];clock=[0.0]
        with open(self.root/'sync.lock','a') as lock:
            m.fcntl.flock(lock,m.fcntl.LOCK_EX)
            def sleep(t):clock[0]+=t
            with self.assertRaises(m.RefreshInProgress):
                m.refresh(self.root,lambda script:calls.append(script),clock=lambda:clock[0],sleep=sleep)
        bound=m.REFRESH_BUDGET_SECONDS-m.OSA_TIMEOUT_SECONDS
        self.assertGreaterEqual(clock[0],bound);self.assertLessEqual(clock[0],bound+0.1);self.assertEqual(calls,[])
    def test_waiting_for_a_concurrent_certifier_reuses_its_result_without_query(self):
        calls=[];sleeps=[]
        lock=open(self.root/'sync.lock','a');m.fcntl.flock(lock,m.fcntl.LOCK_EX)
        try:
            def sleep(t):
                sleeps.append(t)
                if len(sleeps)==1:
                    # The holder certifies after this call began, then releases the lock.
                    m.mark_status(self.root,'certified',lambda:NOW+130)
                    m.fcntl.flock(lock,m.fcntl.LOCK_UN)
            result=m.refresh(self.root,lambda script:calls.append(script),now=lambda:NOW+120,sleep=sleep,clock=lambda:0.0)
        finally:lock.close()
        self.assertEqual((calls,result['checkedAt']),([],NOW))
    def test_waiting_for_a_failed_certifier_certifies_on_its_own(self):
        lock=open(self.root/'sync.lock','a');m.fcntl.flock(lock,m.fcntl.LOCK_EX);sleeps=[]
        old=json.loads((self.root/'active.json').read_text())
        latest=m.cached_latest_script(old['sourceID'],old['sourceModified']);calls=[]
        try:
            def sleep(t):
                sleeps.append(t)
                if len(sleeps)==1:
                    m.mark_status(self.root,'unavailable',lambda:NOW+130)   # the holder could not reach Notes
                    m.fcntl.flock(lock,m.fcntl.LOCK_UN)
            def query(script):
                calls.append(script)
                if script==latest:return f.FAST_ID
                self.fail('unexpected Notes query')
            result=m.refresh(self.root,query,now=lambda:NOW+120,sleep=sleep,clock=lambda:0.0)
        finally:lock.close()
        self.assertEqual((calls,result['sourceSHA256']),([latest],old['sourceSHA256']))
    def test_waiting_on_a_certifier_that_could_not_reach_notes_keeps_the_cooldown(self):
        lock=open(self.root/'sync.lock','a');m.fcntl.flock(lock,m.fcntl.LOCK_EX);sleeps=[]
        try:
            def sleep(t):
                sleeps.append(t)
                if len(sleeps)==1:
                    m.mark_status(self.root,'unavailable',lambda:NOW+130)
                    m.fcntl.flock(lock,m.fcntl.LOCK_UN)
            def notes(text,timeout):self.fail('no query may pile onto an unavailable Notes')
            with self.assertRaises(m.RefreshCooldown):
                m.refresh(self.root,now=lambda:NOW+131,sleep=sleep,clock=lambda:0.0,osa_runner=notes)
        finally:lock.close()
    def test_invalid_marker_is_repaired_only_by_live_certification(self):
        # A marker nothing else may rewrite (here observedAt beyond the clock
        # skew bound) keeps cached use closed, and the live path certifies and
        # replaces it, on a fake osascript (never the owner's Notes).
        (self.root/'refresh-status.json').write_text(json.dumps(dict(schema=1,outcome='certified',
            cacheBlocked=False,observedAt=m.time.time()+10_000)))
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+120)
        old=json.loads((self.root/'active.json').read_text());calls=[]
        lookup=m.cached_note_metadata_script(old['sourceID'],old['sourceModified'])
        latest=m.cached_latest_script(old['sourceID'],old['sourceModified'])
        def notes(text,timeout):
            calls.append(text)
            if text==lookup:return f.FAST_INDEX
            if text==latest:return f.FAST_ID
            self.fail('unexpected Notes query')
        m.refresh(self.root,now=lambda:NOW+4000,osa_runner=notes)
        self.assertEqual(calls,[lookup,latest])
        self.assertEqual(m.refresh_status(self.root)['outcome'],'certified')
        self.assertEqual(m.verified_snapshot(self.root,now=lambda:NOW+4001)['checkedAt'],NOW+4000)
    def test_targeted_note_gone_falls_back_to_current_canonical_note(self):
        old=json.loads((self.root/'active.json').read_text());calls=[]
        lookup=m.cached_note_metadata_script(old['sourceID'],old['sourceModified'])
        replacement=f.OTHER_ID+'\t99'
        def notes(text,timeout):
            calls.append(text)
            if text==lookup:raise f.NOTE_GONE
            if text==m.INDEX_SCRIPT:return replacement
            if 'plaintext' in text:return f.SOURCE
            self.fail('unexpected Notes query')
        m.refresh(self.root,now=lambda:NOW+4000,osa_runner=notes)
        current=json.loads((self.root/'active.json').read_text())
        self.assertEqual((current['sourceID'],current['sourceSHA256']),(f.OTHER_ID,old['sourceSHA256']))
        self.assertFalse(m.refresh_status(self.root)['cacheBlocked'])
        self.assertEqual(m.verified_snapshot(self.root,now=lambda:NOW+4001)['sourceID'],f.OTHER_ID)
    def test_targeted_cached_note_metadata_precedes_any_global_scan(self):
        calls=[];old=json.loads((self.root/'active.json').read_text())
        targeted=m.cached_note_metadata_script(old['sourceID'],old['sourceModified'])
        def query(script):
            calls.append(script)
            if script==targeted:return f.FAST_INDEX
            if script==m.cached_latest_script(old['sourceID'],old['sourceModified']):return f.FAST_ID
            self.fail('no full index or body needed')
        m.refresh_locked(self.root,query,now=lambda:NOW+120,targeted=True)
        self.assertEqual(calls[0],targeted)
        self.assertIn('set targetNote to note id',targeted)
        self.assertNotIn('every note',targeted)
    def test_unchanged_known_note_does_not_hide_newer_canonical_note(self):
        old=json.loads((self.root/'active.json').read_text());calls=[]
        targeted=m.cached_note_metadata_script(old['sourceID'],old['sourceModified'])
        latest=m.cached_latest_script(old['sourceID'],old['sourceModified'])
        newer=f.OTHER_ID+'\t101';new_source=f.SOURCE+'new policy rule\n'
        def query(script):
            calls.append(script)
            if script==targeted:return f.FAST_INDEX  # prior note is unchanged
            if script==latest:return f.FAST_ID+'\n'+f.OTHER_ID  # newer canonical candidate exists
            if script==m.INDEX_SCRIPT:return f.FAST_INDEX+'\n'+newer
            if 'plaintext' in script:
                self.assertIn(f.OTHER_ID,script)
                return new_source
            self.fail('unexpected query')
        m.refresh_locked(self.root,query,now=lambda:NOW+4000,targeted=True)
        current=json.loads((self.root/'active.json').read_text())
        self.assertEqual(calls[:2],[targeted,latest])
        self.assertEqual(calls.count(m.INDEX_SCRIPT),2)  # selection + race recheck
        self.assertEqual(current['sourceID'],f.OTHER_ID)
        self.assertEqual(current['sourceModified'],'101')
        self.assertEqual(current['sourceSHA256'],m.sha(new_source+'\n'))
        self.assertNotEqual(current['sourceSHA256'],old['sourceSHA256'])

    def test_latest_candidate_timeout_after_unchanged_id_never_renews_cache(self):
        before=(self.root/'active.json').read_bytes();old=json.loads(before);calls=[]
        targeted=m.cached_note_metadata_script(old['sourceID'],old['sourceModified'])
        def query(script):
            calls.append(script)
            if script==targeted:return f.FAST_INDEX
            self.assertEqual(script,m.cached_latest_script(old['sourceID'],old['sourceModified']))
            raise subprocess.TimeoutExpired('osascript',20)
        with self.assertRaises(subprocess.TimeoutExpired):
            m.refresh_locked(self.root,query,now=lambda:NOW+4000,targeted=True)
        self.assertEqual(len(calls),2)  # no full index, body or immediate retry
        self.assertEqual((self.root/'active.json').read_bytes(),before)

    def test_targeted_rename_with_no_canonical_note_left_blocks_cache(self):
        # Renamed out of the canonical name and no other canonical note: the
        # index finds none, so the cache stays blocked (fail-closed).
        calls=[]
        with self.assertRaisesRegex(ValueError,'No canonical'):
            m.refresh_locked(self.root,lambda script:calls.append(script) or 'not_canonical',now=lambda:NOW+120,targeted=True)
        self.assertEqual(len(calls),2)  # the known note's metadata, then the canonical index
        self.assertTrue(m.refresh_status(self.root)['cacheBlocked'])
    def test_targeted_timeout_sends_no_full_index(self):
        calls=[]
        def query(script):calls.append(script);raise subprocess.TimeoutExpired('osascript',20)
        with self.assertRaises(subprocess.TimeoutExpired):m.refresh_locked(self.root,query,targeted=True)
        self.assertEqual(len(calls),1)
    def test_observed_change_then_capture_timeout_does_not_reuse_old_policy(self):
        old=json.loads((self.root/'active.json').read_text());before=(self.root/'active.json').read_bytes()
        newer=f.FAST_INDEX.replace('100','101')
        def query(script):
            if script==m.INDEX_SCRIPT:return newer
            if 'plaintext' in script:raise subprocess.TimeoutExpired('osascript',20)
            return ''
        with self.assertRaises(subprocess.TimeoutExpired):m.refresh(self.root,query,now=lambda:NOW+120)
        self.assertEqual((self.root/'active.json').read_bytes(),before)
        self.assertTrue(m.refresh_status(self.root)['cacheBlocked'])
        with self.assertRaises(ValueError):m.verified_snapshot(self.root,now=lambda:NOW+121)
    def test_unavailable_cooldown_before_real_notes_query(self):
        # The production transport path, with osascript replaced: a cooldown
        # regression fails this test instead of sending an Apple event to Notes.
        m.mark_status(self.root,'unavailable',lambda:NOW+100)
        def notes(text,timeout):self.fail('the cooldown must stop before any osascript call')
        with self.assertRaises(m.RefreshCooldown):m.refresh(self.root,now=lambda:NOW+101,osa_runner=notes)
    def test_launch_failure_does_not_relabel_cache_as_live_or_extend_it(self):
        result=m.cached_if_valid(self.root,now=lambda:NOW+120,
            launch=lambda *a,**kw:(_ for _ in ()).throw(OSError('spawn failed')))
        self.assertEqual((result['mode'],result['backgroundRefresh'],result['checkedAt']),
                         ('last_verified_snapshot','launch_unavailable',NOW))
if __name__=='__main__':unittest.main()
