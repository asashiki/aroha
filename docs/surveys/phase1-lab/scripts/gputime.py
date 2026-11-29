import re, subprocess
def proc_gpu_ns(pid):
    """Sum of accumulatedGPUTime (ns, at the actual clock) over all AGX user clients created by pid."""
    o = subprocess.run(["ioreg", "-r", "-c", "AGXDeviceUserClient", "-d", "1", "-l", "-w0"], capture_output=True, text=True).stdout
    tot = 0
    for blk in o.split("+-o "):
        if re.search(rf'"IOUserClientCreator" = "pid {pid},', blk):
            tot += sum(int(x) for x in re.findall(r'"accumulatedGPUTime"=(\d+)', blk))
    return tot
