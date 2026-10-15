# Dated evidence behind the rules in `SKILL.md`

Each section records the observation that a rule in `SKILL.md` rests on. Read a
section when a rule seems wrong, and re-check the cluster before changing it.

## The CPU-to-GPU ratio

On 2026-10-04, `qsub` rejected the interactive standby request
`ncpus=8:ngpus=2` with `qsub: Please maintain cpu/gpu ratio as 16` and exit
status 32. On 2026-10-08 (23:40 IST) the ratio was checked three ways, and no
queue enforced it:

- **Held batch probes** (`qsub -h`) of `ncpus=4:ngpus=1`, `8:1`, `8:2` and
  `16:1` were accepted in `high`, `standard` and `standard_ext`, all twelve, and
  `qstat -f` showed the `select` unchanged, so no hook raised the CPUs.
- **An interactive probe** in `high`, `ncpus=4:ngpus=1`, was accepted and
  queued; its comment named only `std_high_gpu_quota`.
- **Other users' running jobs**, submitted that day, below 16:1: about 36 batch
  and 7 interactive in `standard`, about 30 batch and 5 interactive in
  `standard_ext`, as low as 4 CPUs per GPU. Every running job in `high` was at
  exactly 16:1, so `high` has no running proof, only the accepted probes.

The rule was therefore off in all three queues for both kinds of job on
2026-10-08, and on four days earlier, so the admins switch it.

## Job size against free GPUs per node

On 2026-10-07/08, four 8-GPU jobs and then eight 4-GPU jobs waited 21 hours in
`standard`. The same 32 cells, resubmitted as 2-GPU jobs to `standard_ext`,
started within one minute.

## The estimate of `std_high_gpu_quota` usage

The sum of the GPUs in use in `standard` and `high` read 246 against the limit
of 242 while 2-GPU jobs still started. The sum is therefore only an estimate.

## `high_ext`

On 2026-10-08, `high_ext` showed `enabled = False` and `started = False`.

## Sub-node `CUDA_VISIBLE_DEVICES`

PBS did not set `CUDA_VISIBLE_DEVICES` for a job with fewer than 8 GPUs on
2026-07-12 (job 35247). On amilan006 on 2026-08-19 (job 49324), it arrived
pre-set as a GPU UUID. The research-workflow submission helper emitted the
device pick in its generated PBS scripts from 2026-08-18 until the helper was
retired on 2026-10-15; hand-written PBS scripts now make the pick themselves.

## The `debug` queue

The `debug` queue was probed on 2026-10-09 (jobs 104610 and 104613). It runs on
the same nodes as the training runs (A100-SXM4-80GB, AMD EPYC 7763, 1 TB RAM),
`~/GraphWNO` works there, and only the requested GPUs and CPUs are visible. It
costs nothing, has no GPU quota or per-user cap listed, and accepts batch and
interactive jobs; both probes started at once. A walltime above `00:30:00` is
rejected with `Job violates queue and/or server resource limits`, exit 188.

## Proxy on compute nodes

Compute nodes reached the proxy `10.10.78.61:3128` on 2026-08-06 (amilan003,
amilan005 and amilan006, PBS job 44328). Any older wording that says the compute
nodes are air-gapped is wrong.

## `conda` in a batch shell

There is no conda init in `~/.bashrc` and no `conda.sh` anywhere under `$HOME`;
conda comes from the `anaconda/2025.06` module. Calling the environment's own
interpreter by path is what every working PBS script in the ESDM repository
already does.

## A queue copied from an older script, and `qmove` against the quota

On 2026-10-16 (00:30 IST) a 1-GPU verification job of unit `turb3d-cache-identity`
was submitted with `-q standard`, copied from an older unit script. It waited with
the comment `would exceed overall limit on resource std_high_gpu_quota`: `standard`
held 231 GPUs and `high` 11, the whole pool of 242, while `standard_ext` used 105
of its 162. `qmove standard_ext 109564.pragya` moved the job, but one scheduler
cycle later it still waited with the same comment. The same script, deleted and
submitted afresh with `-q standard_ext` (job `109574.pragya`), started at once on
`amilan014`.
