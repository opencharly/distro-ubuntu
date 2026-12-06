#!/usr/bin/env bash
# charly-runner-reclaim — release a finished job's page cache back to the host.
#
# Shipped by the `github-runner-ubuntu` candy and wired as the Actions runner's
# job-completed hook (ACTIONS_RUNNER_HOOK_JOB_COMPLETED in the runner `.env`). A job
# writes its build output through the page cache; the files stay cached, clean and
# cold, until the guest is under memory pressure, so a runner VM's RAM fills with
# cache it will never read again. At the job boundary the cache is cold by
# definition, so this hook asks the kernel to reclaim the file pages charged to the
# runner's own service cgroup (cgroup v2 `memory.reclaim`). The pages become free,
# and the VM's virtio balloon (free page reporting) hands them back to the host.
#
# Runs as the runner user and re-executes itself through ONE sudoers entry
# (/etc/sudoers.d/charly-runner-reclaim) that allows exactly this command. It only
# ever touches an `actions.runner.*.service` cgroup, and it never fails a job: the
# reclaim is a release, and a partial one (EAGAIN) is a normal outcome, reported.
set -uo pipefail

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -n /usr/local/sbin/charly-runner-reclaim.sh
fi

cg=$(sed -n 's/^0:://p' /proc/self/cgroup)
case "$cg" in
  /system.slice/actions.runner.*.service) ;;
  *)
    echo "charly-runner-reclaim: not inside an Actions runner service cgroup ('${cg}'); nothing to reclaim"
    exit 0
    ;;
esac

dir="/sys/fs/cgroup${cg}"
file_bytes=$(awk '$1 == "file" { print $2 }' "${dir}/memory.stat")
if [ -z "$file_bytes" ] || [ "$file_bytes" -eq 0 ]; then
  echo "charly-runner-reclaim: ${cg} holds no file pages"
  exit 0
fi

if echo "$file_bytes" > "${dir}/memory.reclaim" 2>/dev/null; then
  outcome="reclaimed"
else
  outcome="partially reclaimed (the kernel freed less than requested)"
fi
left=$(awk '$1 == "file" { print $2 }' "${dir}/memory.stat")
echo "charly-runner-reclaim: ${outcome} ${cg}: file pages $((file_bytes / 1048576)) MiB -> $((left / 1048576)) MiB"
exit 0
