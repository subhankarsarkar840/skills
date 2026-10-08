#!/bin/bash
# Where can GPU jobs start right now? Read-only; uses only qstat and pbsnodes, so it is allowed on a login node.
#
# Prints, in this order:
#   1. every max_run_res quota (server-wide from qstat -Bf, and per queue), and the free GPUs of every pool:
#        standard + high share the server-wide limit std_high_gpu_quota (242 on 2026-10-08); PBS does not print
#        its usage, so the free GPUs are estimated as 242 - (standard GPUs in use + high GPUs in use);
#        standard_ext has its own limit (max_run_res.ngpus, 162 on 2026-10-08);
#        high_ext is listed with its enabled/started state, because it has been disabled;
#   2. this user's running and queued jobs in each queue, against the per-user caps of that queue;
#   3. every online node with at least one free GPU: free GPUs and free CPUs.
# A job of N GPUs on one node starts only if its pool has >= N free GPUs, its queue has a free running slot for
# this user, and some node has >= N free GPUs (and enough free CPUs). Usage: free_gpus.sh

queue_value() {
    # The value of one attribute of one queue, or "-" when the queue does not set it.
    local queue="$1" attribute="$2"
    local value
    value=$(qstat -Qf "$queue" 2>/dev/null | awk -v key="$attribute" '$1 == key {print $3}' | head -1)
    echo "${value:--}"
}

limit_value() {
    # The number inside a limit such as "[o:PBS_ALL=242]" or "[u:PBS_GENERIC=10]", or "-" when unset.
    local text="$1"
    local number
    number=$(sed -n 's/.*=\([0-9][0-9]*\)\].*/\1/p' <<< "$text")
    echo "${number:--}"
}

echo "== 1. Quotas and free GPUs per pool ($(date '+%Y-%m-%d %H:%M'))"
# Every server-wide run limit (qstat -Bf). std_high_gpu_quota is one of them: it is set on the server, not on a
# queue, and PBS does not print how much of it is in use.
echo "server-wide run limits:"
qstat -Bf | grep -E '^\s*max_run_res\.' | sed 's/^ */  /'
standard_used=$(queue_value standard resources_assigned.ngpus)
high_used=$(queue_value high resources_assigned.ngpus)
shared_limit=$(limit_value "$(qstat -Bf | grep 'max_run_res.std_high_gpu_quota')")
shared_used=$(( ${standard_used/-/0} + ${high_used/-/0} ))
# The estimate: the GPUs in use in standard and high. On 2026-10-08 it read 225 + 21 = 246 against the limit of
# 242 while 2-GPU jobs still started, so some jobs count differently. Only the comment of a queued job is exact.
echo "standard + high : limit std_high_gpu_quota=$shared_limit, GPUs in use $standard_used + $high_used = $shared_used," \
     "estimated free $(( ${shared_limit/-/0} - shared_used )) (cost_factor standard" \
     "$(queue_value standard resources_available.cost_factor), high $(queue_value high resources_available.cost_factor))"
for queue in standard high standard_ext high_ext; do
    # Every run limit the queue sets itself.
    queue_limits=$(qstat -Qf "$queue" | grep -E '^\s*max_run_res\.' | sed 's/^ *//' | tr '\n' ' ')
    echo "$queue limits: ${queue_limits:-none}"
done
for queue in standard_ext high_ext; do
    used=$(queue_value "$queue" resources_assigned.ngpus)
    limit=$(limit_value "$(qstat -Qf "$queue" | grep 'max_run_res.ngpus')")
    free="-"
    if [[ "$limit" != "-" ]]; then
        free=$(( limit - ${used/-/0} ))
    fi
    echo "$queue : limit $limit, in use $used, free $free, cost_factor $(queue_value "$queue" resources_available.cost_factor)," \
         "enabled $(queue_value "$queue" enabled), started $(queue_value "$queue" started)"
done

echo "== 2. Jobs of $USER per queue (running / queued) against the per-user caps"
for queue in standard standard_ext high; do
    running=$(qstat -u "$USER" "$queue" 2>/dev/null | awk '$10 == "R"' | wc -l)
    queued=$(qstat -u "$USER" "$queue" 2>/dev/null | awk '$10 == "Q" || $10 == "H"' | wc -l)
    run_cap=$(limit_value "$(qstat -Qf "$queue" | grep -E '^\s*max_run = ')")
    queue_cap=$(limit_value "$(qstat -Qf "$queue" | grep -E '^\s*max_queued = .*u:')")
    echo "$queue : running $running (cap $run_cap), queued $queued (cap $queue_cap)"
done

echo "== 3. Online nodes with free GPUs (free GPUs, free CPUs), largest first"
pbsnodes -a 2>/dev/null | awk '
    /^[A-Za-z]/ { node = $1 }
    /^ *state =/ { state = $3 }
    /resources_available.ngpus/ { gpus = $3 }
    /resources_assigned.ngpus/ { used_gpus = $3 }
    /resources_available.ncpus/ { cpus = $3 }
    /resources_assigned.ncpus/ { used_cpus = $3 }
    /^$/ {
        if (node != "" && state !~ /offline|down|unknown/ && gpus - used_gpus > 0)
            printf "%-12s free_gpus=%d free_cpus=%d state=%s\n", node, gpus - used_gpus, cpus - used_cpus, state
        node = ""; state = ""; gpus = 0; used_gpus = 0; cpus = 0; used_cpus = 0
    }' | sort -t= -k2 -nr
