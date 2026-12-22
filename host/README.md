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

## Thirty-four entry points

| Entry point | Grid is in | Arguments | Read? |
|---|---|---|---|
| `hipLaunchKernel` | blocks | `void **args` | yes |
| `hipModuleLaunchKernel` | blocks | `kernelParams` | yes |
| `hipModuleLaunchKernel` | blocks | `extra` | no, refused |
| `hipExtModuleLaunchKernel` | **work items** | `kernelParams` | yes, divided |
| `hipExtModuleLaunchKernel` | work items | `extra` | no, refused |
| `hipGraphAddKernelNode` | blocks | `kernelParams` | yes |
| `hipGraphAddKernelNode` | blocks | `extra` | no, refused |
| `hipGraphKernelNodeSetParams` | blocks | `kernelParams` | yes |
| `hipGraphExecKernelNodeSetParams` | blocks | `kernelParams` | yes |
| `hipGraphInstantiate` | no kernel | none | handles only |
| `hipGraphInstantiateWithFlags` | no kernel | none | handles only |
| `hipGraphLaunch` | no kernel | none | handles only |
| `hipGraphAddMemcpyNode1D` | no kernel | dst, src, bytes | yes, both extents |

The last three launch no kernel of their own. They are hooked for their
handles, which is what ties a run to the parameters it uses; see "Graphs".

`hipModuleLaunchKernel` is the one a framework uses when it loads a code
object at run time rather than linking the kernel into the program. Its
`kernelParams` has the same layout as `hipLaunchKernel`'s `args`: one
pointer per argument, in order. Its grid is in blocks, the same unit as
`hipLaunchKernel`'s first `dim3`, so nothing is scaled.

That unit is worth saying out loud, because the HIP header calls `gridDimX`
"X grid dimension specified as multiple of blockDimX", which reads either
way. It was settled by running it on a gfx906 card. The probe passes 128
where the grid goes and 64 work items to a block, and the kernel reports
what it actually got:

    passed gridArg=128 blockArg=64
    kernel saw gridDim.x=128 blockDim.x=64, work items run=8192
    VERDICT: grid argument counts BLOCKS

8192 is 128 x 64, so the 128 was read as blocks. Three things in the
official headers agree, and were how the unit was picked before the run:

- HIP's own NVIDIA back end passes `gridDimX` straight to `cuLaunchKernel`,
  whose grid is in blocks.
- Two launch-parameter structs in the same HIP header document their
  `gridDimX` as "Width(X) of grid in blocks".
- The note under the function computes total work items as
  `gridDim.x * blockDim.x`, which only holds if `gridDim` counts blocks.

Had it gone the other way, every bound P0-1 checks would be off by the block
size, and the tool would report PASS on launches that run far past the end.

The other form, where `kernelParams` is null and `extra` points at one
packed buffer behind `HIP_LAUNCH_PARAM_BUFFER_POINTER`, is **refused**.
Reading it needs the ABI's padding rules for the kernel's exact argument
list. Guessing them would not fail loudly; it would shift every argument
after the first mistake and produce a case file that checks the wrong
numbers. A refusal says the launch was seen and not read.

A module function is an opaque handle, not a symbol in the process, so a
module launch records no symbol name. Pass `--names` if you want readable
argument names in the case file.

### The one that counts work items

`hipExtModuleLaunchKernel` is the exception, and the header is explicit
about it:

    @param [in] globalWorkSizeX  X grid dimension specified in work-items.
    @param [in] localWorkSizeX   X block dimension specified in work-items.

Against `hipModuleLaunchKernel`'s "X grid dimension specified as multiple of
blockDimX". HIP writes "in work-items" when it means work items, which is
the clearest evidence that the other one does not.

A gfx906 run confirms both at once. The same launch, written each way, gives
the kernel the same shape:

    hipModuleLaunchKernel(grid=128, block=64)
      kernel saw gridDim.x=128 blockDim.x=64 items=8192
    hipExtModuleLaunchKernel(globalWorkSize=8192, localWorkSize=64)
      kernel saw gridDim.x=128 blockDim.x=64 items=8192

So the library divides the global work size by the block size, and a trace
is always in blocks whichever entry point produced it.

When the division is not exact the launch is **refused**, not rounded. A
case file states a grid in blocks, and rounding would put a partial block
into the launch the spec reasons about.

Graph nodes are interposed too, at the calls that set their parameters
rather than at the launch. See "Graphs" below.

## One signature describes one kernel

`RKV_SIG` is the shape of **one** argument list. If the application launches
several different kernels, the others would be read by the wrong shape, and
reading an argument list by the wrong shape reads past its end.

Capture one launch at a time:

    RKV_ONLY=0 RKV_SIG=... RKV_TRACE=trace.jsonl LD_PRELOAD=... ./my_app

Every other launch is then passed through untouched. Run once without
`RKV_SIG` first to see how many launches there are and in what order.

## What it hooks, and what it does not

It interposes thirty-four entry points. Six carry kernel parameters:
`hipLaunchKernel`, `hipModuleLaunchKernel`, `hipExtModuleLaunchKernel`,
`hipGraphAddKernelNode`, `hipGraphKernelNodeSetParams` and
`hipGraphExecKernelNodeSetParams`. Three carry only handles, to tie a run
to the parameters it uses: `hipGraphInstantiate`,
`hipGraphInstantiateWithFlags` and `hipGraphLaunch`.

Three more are graph nodes that are not kernels:

| Entry point | What it records |
|---|---|
| `hipGraphAddHostNode` | The node and its callback address. A host callback runs arbitrary host code, so it is refused by name rather than passed over. |
| `hipGraphAddMemsetNode` | The destination's extent, as a copy with one side, so P0-9 decides it. A 2D memset's extent allows for its pitch. |
| `hipGraphAddEmptyNode` | The node. It touches no memory, and it makes the node census add up. |

Two more are a graph's own allocations:

| Entry point | What it records |
|---|---|
| `hipGraphAddMemAllocNode` | The device pointer the node will produce and how big it will be. `hipPointerGetAttribute` answers for memory that exists, and a graph allocation does not exist until the graph runs, so this is the only place that extent can come from. |
| `hipGraphAddMemFreeNode` | The node and the pointer. Whether a copy is ordered before or after the free is a question about the graph's edges rather than its nodes, and this library does not answer it. |

A refused extent carries its pointer for this reason: without it the
allocation node and the copy node could not be joined.

Two record a graph's edges, which are the whole of the ordering between its
nodes and so the whole of spec P0-14:

| Entry point | What it records |
|---|---|
| `hipGraphAddDependencies` | Each edge it adds, one record per edge. Without this hook an edge made after its nodes exist is invisible, and the graph that carries it reads as unordered: a correct graph reported as broken. |
| `hipGraphRemoveDependencies` | That an edge was removed. There is no sound way to subtract one record from another here, so the removal is recorded and P0-14 refuses the graph. |

Every graph-add entry point also records the dependency array it was given,
so a node's edges are recorded wherever they are declared.

## Ordering outside a graph

P0-16 reads these seven. A graph's edges are not the only thing that
orders work, and none of what follows involves a graph at all.

| Entry point | What it records |
|---|---|
| `hipMemcpyAsync` | The stream, and both footprints when the runtime will state them. A copy whose source or destination lies outside any allocation the capture saw is refused, not guessed. |
| `hipMemsetAsync` | The stream and the destination footprint. A memset reads nothing, so its read span is empty. |
| `hipEventRecord` | That this point in this stream records this event. |
| `hipStreamWaitEvent` | That this point in this stream waits for that event. The pair is what orders two streams against each other. |
| `hipStreamCreateWithFlags` | The flags, which say whether the stream takes part in the null stream's implicit synchronisation. A stream the capture never saw created is read as **blocking**, because that keeps ordering rather than dropping it. |
| `hipStreamSynchronize` | That the host waited for one stream, so everything issued afterwards follows everything issued before it on that stream. |
| `hipDeviceSynchronize` | The same across every stream. |

A kernel launch is recorded with its stream, so P0-16 knows what orders
it. It is still refused, because the trace does not carry what a kernel
touches, and a pair cannot be judged without both footprints.

## The edge census

Hooking one more entry point does not prove the record is complete. Stream
capture builds a graph's edges from stream order and never passes a
dependency array at all, so a fully ordered graph can carry no dependency
record whatsoever.

So at instantiate the library asks the runtime itself, with
`hipGraphGetEdges`, and records the answer beside the node census:

    {"record":"edgecensus","entry":"hipGraphInstantiate",...,"edges":1}

P0-14 refuses any graph whose recorded dependencies do not add up to that
count.

This matters more than the node census does, and in a different direction.
A node nobody saw makes a verdict incomplete, which is a gap. An edge
nobody saw makes a correct graph look broken, which is a false fault. The
count is what turns the second into a refusal.

Two more replace an extent in an executable graph, after any verdict about
it:

| Entry point | What it records |
|---|---|
| `hipGraphExecMemsetNodeSetParams` | A memset node's new extent, against the exec. P0-9 decides it, with the pitch allowed for. |
| `hipGraphExecMemcpyNodeSetParams` | A copy node's new 3D parameters. Decided when the extent is one row of one slice, refused otherwise. |

The exec-side setters that carry no extent need nothing. An event setter
touches no memory. A host setter swaps a callback, and a host node is
refused already, so its verdict cannot go stale. A child-graph setter
changes which graph a child node holds, and that child's own accounting is
what decides it.

Two more can change what an executable graph runs, after it was built and
after any verdict about it:

| Entry point | What it records |
|---|---|
| `hipGraphExecUpdate` | That the exec's parameters were replaced wholesale, from which graph, and whether the runtime accepted it. Only an accepted update retracts a verdict; a refused one leaves the old parameters in place. |
| `hipGraphExecMemcpyNodeSetParams1D` | One copy node's new extents, recorded against the exec. P0-9 decides these, because these are what a run will copy. |

The node census cannot catch either: neither adds a node, so the counts
still add up. A verdict nobody retracted is worse than no verdict.

Four more are graph nodes that are not kernels either, and they do not all
get the same answer:

| Entry point | What it gets |
|---|---|
| `hipGraphAddMemcpyNode` | A verdict when its extent is one row of one slice, which is a flat copy stated in 3D. Past that the bytes it touches depend on the pitch, the xsize and the position, which this library does not model, so it is refused. It is still recorded, so the node counts in the census and is named. |
| `hipGraphAddEventRecordNode` | Recorded. It touches no memory, so it needs no verdict and raises nothing. |
| `hipGraphAddEventWaitNode` | The same. |
| `hipGraphAddChildGraphNode` | The parent's node and the child's handle. A child graph is never instantiated, so it is counted here instead; a child whose own nodes add up is decided rather than refused. |

Two cover stream capture, which is how most frameworks build a graph:

| Entry point | What it records |
|---|---|
| `hipStreamBeginCapture` | That a capture began on this stream. |
| `hipStreamEndCapture` | The graph the capture produced. Every launch recorded on that stream is a node of it, and this is what joins the two. |

A capture makes nodes without any `hipGraphAdd*` call: HIP turns ordinary
launches on a capturing stream into nodes. Each launch hook asks the
runtime, through `hipStreamIsCapturing`, whether its stream is capturing,
and records the stream when it is. Capture spreads from one stream to
another through an event, so asking the runtime is exact where our own
bookkeeping would be a guess.

A capture with no end in the trace is refused: there is no graph handle to
tie its launches to.

At instantiate the library also calls `hipGraphGetNodes` to learn how many
nodes a graph really holds. That count is what tells a complete trace from
one that missed a node kind. It is a call, not an interposition, so it is
not one of the thirteen.


The tenth is not a kernel at all. `hipGraphAddMemcpyNode1D` records a
memory-copy node: the byte count, the direction, and each pointer's base,
size and offset, resolved through the runtime. A pointer the runtime will
not answer for is recorded as refused rather than guessed at, which is the
ordinary case for the host side of a host-to-device copy. P0-9 decides
such a node; see the main README.

A buffer's base and size come from the runtime, through
`hipPointerGetAttribute`. That is exact, and it handles a kernel handed
`buf + offset`: the case file then records the room left from the pointer on,
not the whole allocation.

**It does not interpose `hipMalloc`.** A cluster that limits GPU memory often
does interpose it, and such a library calls `hipMalloc` by name from inside
its own hook. A second hook on that symbol is then re-entered without end,
and the application dies on a stack overflow. Asking the runtime for the
extent avoids the problem, and keeps this library to one hook with no state.

## Graphs

`hipGraphLaunch` takes an executable graph and a stream, and carries no
kernel information at all. The grid, the block and the arguments are fixed
earlier, so the library watches the calls that set them:

| Call | When |
|---|---|
| `hipGraphAddKernelNode` | the node is added to the graph |
| `hipGraphKernelNodeSetParams` | the node's parameters are replaced |
| `hipGraphExecKernelNodeSetParams` | an instantiated graph's node is replaced |

Each is recorded as its own launch, numbered in the order it happened, so a
node that is added and then replaced leaves two records. Pick the one that
matters with `--launch`, or `RKV_ONLY` at capture time.

### Which run used which parameters

Those records say what **may** run. Three more hooks say what did, by
recording handles and nothing else:

| Call | What it ties together |
|---|---|
| `hipGraphInstantiate` | an executable graph to the graph it came from |
| `hipGraphInstantiateWithFlags` | the same |
| `hipGraphLaunch` | a run to the executable graph that ran |

A node records the graph it was added to, so the three join. `rkv.py
capture` prints the result:

```
graph    : node of graph 777, run 2 time(s)
```

and, for parameters that were set but never executed:

```
graph    : node of graph 777, run 0 time(s)
           these parameters were built but never run
```

The handles are pointers in the captured process. They mean nothing outside
it, are written as opaque numbers, and are never dereferenced. A node handle
is recorded only when the call that created it succeeded: a handle from a
failed call would tie a run to parameters that were never installed.

The grid in `hipKernelNodeParams` is a `dim3` named `gridDim`, in blocks,
the same unit as `hipLaunchKernel`'s first `dim3`. Nothing is converted.

The struct's fields are declared in alphabetical order rather than logical
order, so `blockDim` comes **before** `gridDim`. The library asserts the
measured offsets at compile time against whichever HIP builds it, so a
reordering fails the build instead of reading every field from the wrong
place.

**Stream capture needs nothing here.** Between `hipStreamBeginCapture` and
`hipStreamEndCapture`, HIP turns ordinary `hipLaunchKernel` calls into
nodes, and that hook already sees them.

**What this does not settle.** The join says which runs used a set of
parameters, and how many times. It does not say what each run computed: two
runs of the same executable graph with the same parameters get one verdict,
which is correct, because the kernel and its arguments are the same both
times. A run that changed nothing between launches is indistinguishable from
one that did, since there is nothing to change.

Non-kernel nodes are not recorded. A graph holding memory copies or host
callbacks is read for its kernel nodes only, and the others are invisible
here.

This was run on a real device. On an MI50 under ROCm 7.14, a program that
adds a node, instantiates the graph and launches it twice produced:

```
{"record":"launch","entry":"hipGraphAddKernelNode","grid":[4,1,1],
 "block":[64,1,1],"graph":100195179870288,"node":100195179905136, ...}
{"record":"graph","entry":"hipGraphInstantiate","exec":100195179900736,
 "graph":100195179870288}
{"record":"graph","entry":"hipGraphLaunch","exec":100195179900736}
{"record":"graph","entry":"hipGraphLaunch","exec":100195179900736}
```

The kernel wrote the same results with and without the library, so the
interposition is transparent. That trace is kept as
`tests/fixtures/capture_graph_device.jsonl` and the suite joins it.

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
- A graph node's parameters are read when the node is added or replaced,
  not when the graph runs. A node added and never replaced runs as
  recorded. See "Graphs" above for what that does and does not settle.
- The kernel's name is not in the trace unless the binary exports its launch
  stub, which an executable usually does not. Name the kernel with
  `--kernel` when the IR holds more than one.
