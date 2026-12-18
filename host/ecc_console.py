"""ACX720 ECC controller serial client. Requires pyserial for hardware access only.

Mode 3 follows scan progress against a configurable budget. Configure with
``progress --budget 4096`` then ``scrub 1 --mode 3 --interval 0 --limit 8192``.
``progress --no-feedback`` or ``progress --no-guard`` disables one mechanism
for ablation; the scan budget is a target, not a guaranteed deadline.
"""
import argparse
import json
import time

def build_packet(cmd, seq, address=0, payload=0, strobes=15):
    if not 0<=cmd<=255 or not 0<=address<=65535 or not 0<=payload<1<<64:
        raise ValueError('Command/address/payload out of range')
    data=bytearray([0xa5,cmd,seq&255,address&255,address>>8])
    data.extend(payload.to_bytes(8,'little'))
    data.extend([strobes&15,0])
    checksum=0
    for value in data:checksum^=value
    data.append(checksum)
    return bytes(data)

def parse_response(packet,cmd,seq):
    if len(packet)!=16 or packet[0]!=0x5a or packet[1]!=cmd or packet[2]!=(seq&255):
        raise ValueError('Response header/sequence mismatch')
    checksum=0
    for value in packet:checksum^=value
    if checksum:raise ValueError('Response checksum mismatch')
    return dict(status=packet[3],data=int.from_bytes(packet[4:8],'little'),
                raw=int.from_bytes(packet[8:13],'little'),flags=packet[13],bist_phase=packet[14])

class Controller:
    def __init__(self,port,baud=115200):
        import serial
        self.serial=serial.Serial(port,baud,timeout=.1,write_timeout=2)
        self.seq=0
    def close(self):self.serial.close()
    def command(self,cmd,address=0,payload=0,strobes=15):
        seq=self.seq;self.seq=(seq+1)&255
        self.serial.write(build_packet(cmd,seq,address,payload,strobes))
        buf=bytearray();deadline=time.monotonic()+5
        while time.monotonic()<deadline:
            chunk=self.serial.read(16-len(buf))
            buf.extend(chunk)
            while buf and buf[0]!=0x5a:del buf[0]
            if len(buf)==16:
                result=parse_response(bytes(buf),cmd,seq)
                if result['status']&0xc0:raise RuntimeError(f'Hardware rejected command: {result}')
                return result
        raise TimeoutError('No complete reply: check COM port, bitstream, reset and UART cable')
    def configure(self,enabled,mode=2,interval=63,limit=32):
        if mode not in (0,1,2,3) or not 0<=interval<=65535 or not 0<=limit<=65535:
            raise ValueError('Invalid scrub configuration')
        return self.command(0x20,payload=int(enabled)|(mode<<1)|(interval<<8)|(limit<<24))
    def configure_progress(self,budget=4096,feedback=True,guard=True):
        """Set the scan-cycle target and independently switch feedback/guard.

        Configure while scrubbing is disabled when comparing experimental runs.
        The clock continues during stalls; a blocked foreground response can make
        the target unattainable. Stats expose actual round times and overruns.
        """
        if not 1<=budget<=0xffffffff:raise ValueError('budget must be 1..4294967295 cycles')
        return self.command(0x22,payload=budget|((int(bool(feedback))|(int(bool(guard))<<1))<<32))
    def stats(self):
        names=['corrected','uncorrectable','scrubs','repairs','host_requests','max_served_scrub_wait','bist_operations','last_error_addr','bist_fail_addr',
               'scan_rounds','scan_last_cycles','scan_max_cycles','scan_deadline_misses','scan_elapsed','scan_words','scan_budget','progress_flags','progress_style']
        values={name:self.command(0x10,address=i)['data'] for i,name in enumerate(names)}
        flags=self.command(0x10)['flags']
        values.update(initialized=bool(flags&1),bist_busy=bool(flags&2),bist_done=bool(flags&4),bist_fail=bool(flags&8),scrub_enabled=bool(flags&16))
        values.update(feedback_enabled=bool(values['progress_flags']&1),guard_enabled=bool(values['progress_flags']&2))
        return values
    def demo(self):
        # Only address 9 is overwritten; demo is a deliberate, user-invoked test.
        self.configure(False)
        self.command(1,9,0x12345678)
        assert self.command(0,9)['data']==0x12345678
        self.command(2,9,4)
        corrupt=self.command(3,9)
        fixed=self.command(0,9)
        assert corrupt['status']==1 and fixed['status']==1 and fixed['data']==0x12345678
        assert self.command(3,9)['status']==0
        self.command(2,9,3)
        double=self.command(0,9)
        assert double['status']==2
        rejected=self.command(1,9,0,strobes=1)
        assert rejected['status']==6
        self.command(1,9,0x12345678)
        self.command(2,9,1<<17)
        self.configure(True,2,0,16)
        deadline=time.monotonic()+3
        while time.monotonic()<deadline:
            result=self.command(3,9)
            if result['status']==0:break
            time.sleep(.01)
        else:raise AssertionError('Background repair timeout')
        self.configure(False)
        print(json.dumps(dict(result='DEMO_PASS',single_bit=fixed,double_bit=double,partial_write_rejected=rejected,stats=self.stats()),indent=2))

def number(value):return int(value,0)
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--port',required=True);p.add_argument('--baud',type=int,default=115200)
    sub=p.add_subparsers(dest='action',required=True)
    sub.add_parser('demo');sub.add_parser('stats')
    for name in ['read','peek']:
        q=sub.add_parser(name);q.add_argument('address',type=number)
    q=sub.add_parser('write');q.add_argument('address',type=number);q.add_argument('value',type=number);q.add_argument('--strobes',type=number,default=15)
    q=sub.add_parser('inject');q.add_argument('address',type=number);q.add_argument('mask',type=number)
    q=sub.add_parser('scrub');q.add_argument('enabled',type=int,choices=[0,1]);q.add_argument('--mode',type=int,choices=[0,1,2,3],default=2);q.add_argument('--mode3',dest='mode',action='store_const',const=3,help='shorthand for --mode 3');q.add_argument('--interval',type=int,default=63);q.add_argument('--limit',type=int,default=32)
    q=sub.add_parser('progress',help='mode 3 scan budget and feedback/guard ablation switches')
    q.add_argument('--budget',type=number,default=4096);q.add_argument('--no-feedback',action='store_true');q.add_argument('--no-guard',action='store_true')
    q=sub.add_parser('bench');q.add_argument('--count',type=int,default=4096)
    sub.add_parser('bist',help='DESTRUCTIVE March C- test: overwrites ALL words and leaves zero')
    a=p.parse_args();c=Controller(a.port,a.baud)
    try:
        if a.action=='demo':c.demo();return
        if a.action=='stats':result=c.stats()
        elif a.action in ('read','peek'):result=c.command(0 if a.action=='read' else 3,a.address)
        elif a.action=='write':result=c.command(1,a.address,a.value,a.strobes)
        elif a.action=='inject':
            if not 0<=a.mask<1<<39:raise ValueError('Fault mask must fit 39 bits')
            result=c.command(2,a.address,a.mask)
        elif a.action=='scrub':result=c.configure(a.enabled,a.mode,a.interval,a.limit)
        elif a.action=='progress':result=c.configure_progress(a.budget,not a.no_feedback,not a.no_guard)
        elif a.action=='bench':
            if not 1<=a.count<=65535:raise ValueError('count must be 1..65535')
            r=c.command(0x30,payload=a.count)
            result=dict(cycles=r['data'],read_operations=a.count,scrubs_during_benchmark=r['raw'],cycles_per_read=r['data']/a.count,status=r['status'])
        else:
            c.configure(False)
            time.sleep(.01)
            c.command(0x21)
            deadline=time.monotonic()+5
            while time.monotonic()<deadline:
                result=c.stats()
                if result['bist_done']:break
            else:raise TimeoutError('BIST timeout')
            if result['bist_fail']:raise RuntimeError(f'BIST reported failure: {result}')
        print(json.dumps(result,indent=2))
    finally:c.close()
if __name__=='__main__':main()
