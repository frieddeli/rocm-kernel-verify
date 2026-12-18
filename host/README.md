# Capturing a real launch

A case file states a launch: the grid, the block, the argument values and the
size of every buffer. Writing one by hand is easy to get wrong, and a wrong
case file proves the wrong thing. This library records a real launch instead.

## Build it

    make -C host

It needs the HIP headers, not a GPU. The result is `host/librkv_capture.so`.

## Run the application behind it

    export RKV_SIG=$(python3 rkv.py signature --ir kernel.gfx906.ll)
    RKV_TRACE=trace.jsonl LD_PRELOAD=$PWD/host/librkv_capture.so ./my_app

`RKV_SIG` tells the library the shape of the argument list: one term per
argument, `p` for a pointer and `iN` for an integer of N bytes.
`rkv.py signature` prints it straight from the kernel's own IR, so the shape
is exact. The library never guesses a width, and it never reads past an
argument. Without `RKV_SIG` it records the grid, the block and the shared
memory, and says it read no arguments.

## Turn the trace into a case file

    python3 rkv.py capture --trace trace.jsonl --ir kernel.gfx906.ll \
        --names A,B,dst,M,N,K,ldd,kt_per,dst_z_stride --out case.json

The case file comes out with `p0_1`, `p0_2` and `p0_4` already asked for. It
cannot fill in `p0_3`, because no launch states which region the kernel is
supposed to cover. That one is left as `spec_todo_p0_3` for you to complete.

Add `--isa kernel.gfx906.s` and it asks for `p0_5` as well. That spec reads
the assembly and takes nothing from the launch, so a captured case can
always carry it.

Then check it as usual:

    python3 rkv.py check --case case.json

## One signature describes one kernel

`RKV_SIG` is the shape of **one** argument list. If the application launches
several different kernels, the others would be read by the wrong shape, and
reading an argument list by the wrong shape reads past its end.

Capture one launch at a time:

    RKV_ONLY=0 RKV_SIG=... RKV_TRACE=trace.jsonl LD_PRELOAD=... ./my_app

Every other launch is then passed through untouched. Run once without
`RKV_SIG` first to see how many launches there are and in what order.

## What it hooks, and what it does not

It interposes `hipLaunchKernel` and nothing else.

A buffer's base and size come from the runtime, through
`hipPointerGetAttribute`. That is exact, and it handles a kernel handed
`buf + offset`: the case file then records the room left from the pointer on,
not the whole allocation.

**It does not interpose `hipMalloc`.** A cluster that limits GPU memory often
does interpose it, and such a library calls `hipMalloc` by name from inside
its own hook. A second hook on that symbol is then re-entered without end,
and the application dies on a stack overflow. Asking the runtime for the
extent avoids the problem, and keeps this library to one hook with no state.

## When something goes wrong

Set `RKV_DEBUG` to follow the library step by step. It prints which object
each resolved symbol came from, which is what you need when another
interposed library is in the way:

    [rkv] by version tag = 0x76646ba1e050 in /opt/rocm/lib/libamdhip64.so.7

If it prints that it cannot reach the real `hipLaunchKernel`, another library
has taken that symbol and this one cannot get behind it. The capture is off;
the application is not affected.

## Limits

- One process. It does not follow a launch into a child process.
- One kernel shape per run. Use `RKV_ONLY` when the application launches more
  than one kind of kernel.
- `hipLaunchKernel` only. A kernel launched through
  `hipModuleLaunchKernel` or `hipGraphLaunch` is not recorded.
- The kernel's name is not in the trace unless the binary exports its launch
  stub, which an executable usually does not. Name the kernel with
  `--kernel` when the IR holds more than one.
