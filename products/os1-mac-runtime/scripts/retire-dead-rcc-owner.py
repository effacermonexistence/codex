#!/usr/bin/env python3
"""Retire only unchanged, proven-dead RCC owner metadata under the native startup lock.
No Core/CLI execution, signals, lock deletion, database/queue reads or task replay.
"""
import argparse, errno, fcntl, hashlib, json, math, os, pathlib, re, stat, subprocess, time, uuid

MAX_BYTES = 16384
LOCK_SECONDS = 3

def require(condition, message):
    if not condition: raise ValueError(message)

def private(info, *, directory=False):
    require((stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode))
            and info.st_uid == os.getuid() and info.st_mode & 0o077 == 0
            and (directory or info.st_nlink == 1), 'RCC private custody refused')

def dead_pid(pid):
    try: os.kill(pid, 0)
    except OSError as error:
        if error.errno == errno.ESRCH: return True
        raise ValueError('RCC owner PID could not be proved dead') from error
    return False

def native_idle(home, run=subprocess.run, is_dead=dead_pid):
    # Discover OS1 names only. Never inspect unrelated process arguments.
    options=dict(capture_output=True, text=True, timeout=10, check=False)
    names=run(['/usr/bin/pgrep','-a','-x','(OS1App|os1)'], **options)
    if names.returncode == 1:
        require(not names.stdout.strip() and not names.stderr.strip(),'OS1 discovery diagnostics')
        return
    require(names.returncode == 0 and not names.stderr.strip(),'OS1 discovery refused')
    ids=names.stdout.split()
    require(ids and all(re.fullmatch(r'[1-9][0-9]{0,9}', x) for x in ids),'OS1 inventory invalid')
    rows=run(['/bin/ps','-p',','.join(dict.fromkeys(ids)),'-o','pid=,args='], **options)
    if rows.returncode == 1:
        require(not rows.stdout.strip() and not rows.stderr.strip() and all(is_dead(int(x)) for x in ids),
                'OS1 inspection ended without dead-PID evidence')
        return
    require(rows.returncode == 0 and not rows.stderr.strip(),'OS1 inspection refused')
    executables=[str(home/'.local/bin/os1'),str(home/'Applications/OS-1 CLODEX.app/Contents/Resources/os1')]
    for row in rows.stdout.splitlines():
        if not row.strip(): continue
        match=re.fullmatch(r'\s*([1-9][0-9]*)\s+(.+)',row)
        require(match is not None,'OS1 process row invalid')
        args=match.group(2)
        require(not any(args.startswith(exe+' ') and re.match(r'rcc-adapter(?:\s|$)',args[len(exe)+1:])
                        for exe in executables),'RCC native executor still active')

def read_owner(rootfd):
    fd=os.open('transport-owner.json',os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=rootfd)
    try:
        before=os.fstat(fd);private(before)
        require(0 < before.st_size <= MAX_BYTES,'RCC owner size invalid')
        data=b''
        while len(data) <= MAX_BYTES:
            part=os.read(fd,MAX_BYTES+1-len(data))
            if not part: break
            data+=part
        after=os.fstat(fd);named=os.stat('transport-owner.json',dir_fd=rootfd,follow_symlinks=False)
        private(after);private(named)
        require((before.st_dev,before.st_ino,before.st_size,before.st_mtime_ns,before.st_ctime_ns)
                ==(after.st_dev,after.st_ino,len(data),after.st_mtime_ns,after.st_ctime_ns)
                and (after.st_dev,after.st_ino)==(named.st_dev,named.st_ino),'RCC owner mutated while read')
        return data,after
    finally:os.close(fd)

def absent(rootfd,name):
    try:os.stat(name,dir_fd=rootfd,follow_symlinks=False)
    except FileNotFoundError:return True
    return False

def decode_owner(data):
    def unique(pairs):
        result={}
        for key,value in pairs:
            require(key not in result,'RCC duplicate owner field refused')
            result[key]=value
        return result
    return json.loads(data,object_pairs_hook=unique)

def validate_owner(owner,root):
    require(isinstance(owner,dict) and type(owner.get('schema')) is int and owner['schema']==1,'RCC owner schema invalid')
    require(set(owner)=={'schema','pid','startedAt','port','executable','directory','identitySHA256','configurationSHA256','configSHA256'},'RCC owner fields invalid')
    pid=owner.get('pid');started=owner.get('startedAt');port=owner.get('port')
    require(type(pid) is int and 1 < pid <= 2147483647,'RCC PID invalid')
    require(type(started) in (float,int) and math.isfinite(started) and started>0,'RCC start time invalid')
    require(type(port) is int and 49152 <= port <= 65535,'RCC port invalid')
    executable=owner.get('executable');directory=owner.get('directory')
    require(isinstance(executable,str) and executable.startswith('/') and '\0' not in executable,'RCC executable invalid')
    require(isinstance(directory,str) and '\0' not in directory and '..' not in pathlib.Path(directory).parts
            and str(pathlib.Path(directory))==directory and pathlib.Path(directory).parent==root/'transport',
            'RCC owner directory invalid')
    d=pathlib.Path(directory);private(d.lstat(),directory=True)
    require(d.resolve()==d,'RCC owner directory aliases refused')
    for key in ['identitySHA256','configurationSHA256','configSHA256']:
        require(isinstance(owner.get(key),str) and re.fullmatch('[a-f0-9]{64}',owner[key]),'RCC identity digest invalid')
    return pid

def retire(home,expected,*,is_dead=dead_pid,idle=native_idle,clock=time.monotonic,sleep=time.sleep,
           nonce=lambda:str(uuid.uuid4())):
    home=pathlib.Path(home);root=home/'.os1/rcc-runtime'
    require(home.is_absolute() and home.resolve()==home and root.resolve()==root,'RCC root aliases refused')
    private(root.lstat(),directory=True);private(root.parent.lstat(),directory=True)
    require(isinstance(expected,dict) and re.fullmatch('[a-f0-9]{64}',expected.get('sha256','')),'Expected owner digest invalid')
    require(all(isinstance(expected.get(k),str) and re.fullmatch('[0-9]+',expected[k]) for k in ['dev','ino']),
            'Expected owner file identity invalid')
    rootfd=os.open(root,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
    lockfd=None
    try:
        private(os.fstat(rootfd),directory=True)
        lockfd=os.open('transport-start.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW|os.O_NONBLOCK,0o600,dir_fd=rootfd)
        private(os.fstat(lockfd))
        until=clock()+LOCK_SECONDS
        while True:
            try:fcntl.flock(lockfd,fcntl.LOCK_EX|fcntl.LOCK_NB);break
            except BlockingIOError:
                require(clock()<until,'RCC startup lock busy; metadata preserved');sleep(0.05)
        named=os.stat('transport-start.lock',dir_fd=rootfd,follow_symlinks=False);private(named)
        held=os.fstat(lockfd)
        require((held.st_dev,held.st_ino)==(named.st_dev,named.st_ino),'RCC startup lock replaced')
        require(absent(rootfd,'transport-starting.json'),'RCC startup intent unresolved')
        data,info=read_owner(rootfd)
        actual={'sha256':hashlib.sha256(data).hexdigest(),'dev':str(info.st_dev),'ino':str(info.st_ino)}
        require(actual==expected,'RCC owner changed since native quiescence; metadata preserved')
        owner=decode_owner(data);pid=validate_owner(owner,root)
        idle(home)
        require(is_dead(pid) is True,'RCC owner PID is live or reused; metadata preserved')
        # Recheck the exact file after every potentially blocking observation.
        final,finalinfo=read_owner(rootfd)
        require(final==data and (finalinfo.st_dev,finalinfo.st_ino)==(info.st_dev,info.st_ino)
                and absent(rootfd,'transport-starting.json'),'RCC owner/startup changed before retirement')
        require(is_dead(pid) is True,'RCC owner PID became live; metadata preserved')
        token=nonce();require(re.fullmatch('[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}',token),'Invalid quarantine UUID')
        dest='transport-owner-stale-'+token+'.json'
        require(absent(rootfd,dest),'RCC stale destination already exists')
        # Same private directory, same startup flock; preserve exact owner bytes.
        os.rename('transport-owner.json',dest,src_dir_fd=rootfd,dst_dir_fd=rootfd)
        os.fsync(rootfd)
        retired=os.stat(dest,dir_fd=rootfd,follow_symlinks=False);private(retired)
        require((retired.st_dev,retired.st_ino)==(info.st_dev,info.st_ino),'RCC retired metadata identity mismatch')
        fd=os.open(dest,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=rootfd)
        try:require(os.read(fd,MAX_BYTES+1)==data,'RCC retired bytes mismatch')
        finally:os.close(fd)
        require(absent(rootfd,'transport-owner.json') and absent(rootfd,'transport-starting.json'),'RCC owner/startup appeared')
        idle(home)
        return dict(schema=1,hadGateway=False,retiredDeadOwner=True,reason='owner_pid_proved_dead',
            ownerPID=pid,ownerSHA256=actual['sha256'],ownerDevice=actual['dev'],ownerInode=actual['ino'],
            retiredMetadataPath=str(root/dest))
    finally:
        if lockfd is not None:os.close(lockfd)
        os.close(rootfd)

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--home',required=True)
    parser.add_argument('--expected-sha256',required=True);parser.add_argument('--expected-dev',required=True)
    parser.add_argument('--expected-ino',required=True);args=parser.parse_args()
    try:
        result=retire(args.home,dict(sha256=args.expected_sha256,dev=args.expected_dev,ino=args.expected_ino))
        print(json.dumps(result,separators=(',',':')))
    except (OSError,ValueError,subprocess.SubprocessError) as error:
        raise SystemExit('RCC dead-owner retirement refused: '+str(error))
