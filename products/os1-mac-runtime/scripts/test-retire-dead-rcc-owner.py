#!/usr/bin/env python3
"""Temporary synthetic state only; no actual HOME/CLI/Core/provider/Handy access."""
import errno, hashlib, importlib.util, json, os, pathlib, subprocess, sys, tempfile, unittest
from unittest.mock import patch
HERE=pathlib.Path(__file__).parent
spec=importlib.util.spec_from_file_location('retire',HERE/'retire-dead-rcc-owner.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
TOKEN='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
class Tests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.home=pathlib.Path(self.tmp.name).resolve()/'home';self.home.mkdir(mode=0o700)
  (self.home/'.os1').mkdir(mode=0o700);self.root=self.home/'.os1/rcc-runtime';self.root.mkdir(mode=0o700)
  (self.root/'transport').mkdir(mode=0o700);self.directory=self.root/'transport/fixture';self.directory.mkdir(mode=0o700)
  self.owner=self.root/'transport-owner.json';self.lock=self.root/'transport-start.lock';self.lock.write_bytes(b'');self.lock.chmod(0o600)
  self.raw=dict(schema=1,pid=12345,startedAt=100.0,executable='/fixture/node',port=50001,directory=str(self.directory),
    identitySHA256='a'*64,configurationSHA256='b'*64,configSHA256='c'*64)
  self.write(self.raw)
  self.db=self.root/'durable-db';self.db.write_bytes(b'QUEUED\x00RAW_RESULTS');self.db.chmod(0o600)
  self.options=dict(is_dead=lambda pid:True,idle=lambda home:None,nonce=lambda:TOKEN)
 def tearDown(self):self.tmp.cleanup()
 def write(self,data):
  self.owner.write_text(json.dumps(data));self.owner.chmod(0o600)
  info=self.owner.stat();self.expected=dict(sha256=hashlib.sha256(self.owner.read_bytes()).hexdigest(),dev=str(info.st_dev),ino=str(info.st_ino))
 def run_case(self):return m.retire(self.home,self.expected,**self.options)
 def assert_preserved(self):
  self.assertTrue(self.owner.exists());self.assertEqual(self.db.read_bytes(),b'QUEUED\x00RAW_RESULTS');self.assertTrue(self.lock.exists())
 def test_dead_retirement_preserves_exact_bytes_inode_db_and_lock(self):
  data=self.owner.read_bytes();ino=self.owner.stat().st_ino;result=self.run_case()
  self.assertEqual((result['hadGateway'],result['retiredDeadOwner'],result['reason']),(False,True,'owner_pid_proved_dead'))
  target=pathlib.Path(result['retiredMetadataPath']);self.assertEqual(target.read_bytes(),data);self.assertEqual(target.stat().st_ino,ino)
  self.assertFalse(self.owner.exists());self.assertNotIn('queuedTasks',result);self.assertNotIn('requestID',result)
  self.assertEqual(self.db.read_bytes(),b'QUEUED\x00RAW_RESULTS');self.assertTrue(self.lock.exists())
 def test_native_idle_checked_twice(self):
  calls=[];self.options['idle']=lambda home:calls.append(home);self.run_case();self.assertEqual(calls,[self.home,self.home])
 def test_live_reused_pid_refused(self):
  self.options['is_dead']=lambda pid:False
  with self.assertRaisesRegex(ValueError,'live or reused'):self.run_case()
  self.assert_preserved()
 def test_dead_pid_exact_esrch_only(self):
  with patch.object(m.os,'kill',side_effect=ProcessLookupError(errno.ESRCH,'gone')):self.assertTrue(m.dead_pid(123))
  with patch.object(m.os,'kill',side_effect=PermissionError(errno.EPERM,'not allowed')):
   with self.assertRaises(ValueError):m.dead_pid(123)
  with patch.object(m.os,'kill',return_value=None):self.assertFalse(m.dead_pid(123))
 def test_actual_exited_small_child_is_dead(self):
  child=subprocess.Popen([sys.executable,'-c','pass']);child.wait(timeout=5)
  self.assertTrue(m.dead_pid(child.pid))
 def test_permission_error_refused(self):
  def deny(pid):raise PermissionError(errno.EPERM,'fixture')
  self.options['is_dead']=deny
  with self.assertRaises(PermissionError):self.run_case()
  self.assert_preserved()
 def test_changed_sha_refused(self):
  self.owner.write_text(self.owner.read_text()+' ')
  with self.assertRaisesRegex(ValueError,'changed since'):self.run_case()
  self.assert_preserved()
 def test_changed_inode_same_bytes_refused(self):
  raw=self.owner.read_bytes();self.owner.rename(self.root/'old-owner');self.owner.write_bytes(raw);self.owner.chmod(0o600)
  with self.assertRaisesRegex(ValueError,'changed since'):self.run_case()
  self.assert_preserved()
 def test_startup_intent_even_broken_symlink_blocks(self):
  (self.root/'transport-starting.json').symlink_to(self.root/'missing')
  with self.assertRaisesRegex(ValueError,'startup intent'):self.run_case()
  self.assert_preserved()
 def test_owner_symlink_refused(self):
  saved=self.root/'saved';self.owner.rename(saved);self.owner.symlink_to(saved)
  with self.assertRaises(OSError):self.run_case()
  self.assert_preserved()
 def test_lock_symlink_refused(self):
  self.lock.unlink();self.lock.symlink_to(self.root/'missing')
  with self.assertRaises(OSError):self.run_case()
  self.assertTrue(self.owner.exists())
 def test_owner_mode_refused(self):
  self.owner.chmod(0o644)
  with self.assertRaises(ValueError):self.run_case()
  self.assert_preserved()
 def test_lock_mode_refused(self):
  self.lock.chmod(0o644)
  with self.assertRaises(ValueError):self.run_case()
  self.assert_preserved()
 def test_root_mode_refused(self):
  self.root.chmod(0o755)
  with self.assertRaises(ValueError):self.run_case()
  self.assert_preserved()
 def test_owner_hardlink_refused(self):
  os.link(self.owner,self.root/'alias')
  with self.assertRaises(ValueError):self.run_case()
  self.assert_preserved()
 def test_owner_fifo_refused_without_blocking(self):
  self.owner.unlink();os.mkfifo(self.owner,0o600)
  with self.assertRaises(ValueError):self.run_case()
 def test_lock_busy_bounded_and_no_idle_check(self):
  clock=[0.0];self.options['clock']=lambda:clock[0];self.options['sleep']=lambda n:clock.__setitem__(0,clock[0]+n)
  self.options['idle']=lambda home:self.fail('must not inspect native before lock')
  with self.lock.open('r+') as fd:
   m.fcntl.flock(fd,m.fcntl.LOCK_EX)
   with self.assertRaisesRegex(ValueError,'lock busy'):self.run_case()
  self.assertLess(clock[0],3.1);self.assert_preserved()
 def test_malformed_schema_refused(self):
  for key,value in [('schema',True),('schema',2),('pid',True),('pid',1),('startedAt',float('nan')),('port',42),
      ('identitySHA256','bad'),('directory',str(self.root/'outside')),('executable','relative')]:
   with self.subTest(key=key,value=value):
    original=dict(self.raw);original[key]=value;self.write(original)
    with self.assertRaises(ValueError):self.run_case()
    self.assert_preserved()
 def test_duplicate_owner_fields_refused(self):
  payload=json.dumps(self.raw)[:-1]+',"pid":12346}'
  self.owner.write_text(payload);self.owner.chmod(0o600);info=self.owner.stat()
  self.expected=dict(sha256=hashlib.sha256(self.owner.read_bytes()).hexdigest(),dev=str(info.st_dev),ino=str(info.st_ino))
  with self.assertRaisesRegex(ValueError,'duplicate owner'):self.run_case()
  self.assert_preserved()
 def test_unknown_owner_fields_refused(self):
  self.write(dict(self.raw,unknownAuthority=True))
  with self.assertRaisesRegex(ValueError,'owner fields'):self.run_case()
  self.assert_preserved()
 def test_active_native_refused_preserving_owner(self):
  def fail(home):raise ValueError('native active')
  self.options['idle']=fail
  with self.assertRaisesRegex(ValueError,'native active'):self.run_case()
  self.assert_preserved()
 def test_changed_during_observation_refused(self):
  def mutate(home):self.owner.write_text(self.owner.read_text()+' ')
  self.options['idle']=mutate
  with self.assertRaisesRegex(ValueError,'changed before'):self.run_case()
  self.assert_preserved()
 def test_pid_becomes_live_before_retirement_refused(self):
  answers=iter([True,False]);self.options['is_dead']=lambda pid:next(answers)
  with self.assertRaisesRegex(ValueError,'became live'):self.run_case()
  self.assert_preserved()
 def test_destination_exists_never_overwritten(self):
  target=self.root/('transport-owner-stale-'+TOKEN+'.json');target.write_bytes(b'EXISTING')
  with self.assertRaisesRegex(ValueError,'destination already'):self.run_case()
  self.assertEqual(target.read_bytes(),b'EXISTING');self.assert_preserved()
 def test_after_retirement_activity_blocks_install_but_keeps_evidence(self):
  count=[0]
  def active_after(home):
   count[0]+=1
   if count[0]>1:raise ValueError('new native active')
  self.options['idle']=active_after
  with self.assertRaisesRegex(ValueError,'new native active'):self.run_case()
  self.assertFalse(self.owner.exists());self.assertTrue((self.root/('transport-owner-stale-'+TOKEN+'.json')).exists())
  self.assertEqual(self.db.read_bytes(),b'QUEUED\x00RAW_RESULTS')
 def test_process_discovery_scope_and_native_filter(self):
  calls=[]
  def run(argv,**options):
   calls.append(argv)
   return subprocess.CompletedProcess(argv,0,'42\n' if len(calls)==1 else '42 '+str(self.home/'.local/bin/os1')+' rcc-adapter --ticket-file PRIVATE\n','')
  with self.assertRaisesRegex(ValueError,'native executor'):m.native_idle(self.home,run=run)
  self.assertEqual(calls[0],['/usr/bin/pgrep','-a','-x','(OS1App|os1)'])
  self.assertEqual(calls[1],['/bin/ps','-p','42','-o','pid=,args='])
 def test_discovery_failure_not_absence(self):
  def run(argv,**options):return subprocess.CompletedProcess(argv,2,'','denied')
  with self.assertRaises(ValueError):m.native_idle(self.home,run=run)
if __name__=='__main__':unittest.main()
