#!/bin/bash
# Power-cut test for the IPFS image: IPFS must start again after the box loses
# power while it runs. A power cut can leave $IPFS_PATH/api and gateway empty,
# and then start_ipfs's `ipfs config` calls failed with
#   Error: failed to parse multiaddr "": empty multiaddr
# and the container restarted forever (a customer box, several times).
#   docker buildx build --platform linux/amd64 --build-arg UPSTREAM_VERSION=v0.19.1 -t ipfs-test --load build/
#   test/power-cut-test.sh ipfs-test
# Exit code 0 = all passed.
IMG=$1
N=ipfs-test-$$; V=ipfs-test-vol-$$
fail=0; ok() { echo "PASS $*"; }; bad() { echo "FAIL $*"; fail=1; }
cleanup() { docker rm -f $N >/dev/null 2>&1; docker volume rm -f $V >/dev/null 2>&1; }
trap cleanup EXIT
ready() {
  for i in $(seq 1 60); do
    docker logs --since "$1" $N 2>&1 | grep -q "Daemon is ready" && return 0
    docker logs --since "$1" $N 2>&1 | grep -q "^Error:" && return 1
    sleep 2
  done; return 1
}
on_volume() { docker run --rm --platform linux/amd64 -v $V:/d busybox sh -c "$1"; }

t=$(date -u +%Y-%m-%dT%H:%M:%SZ)
docker run -d --name $N --platform linux/amd64 -e PROFILE=custom -e ROUTING=dhtclient -e DATASTORE_STORAGEMAX=1GB \
  -e REPROVIDER_INTERVAL=12h -e SWARM_CONNMGR_LOWWATER=100 -e SWARM_CONNMGR_HIGHWATER=300 -e SWARM_CONNMGR_GRACEPERIOD=20s \
  -v $V:/data/ipfs "$IMG" daemon >/dev/null || { echo "FAIL could not start $IMG"; exit 1; }
ready "$t" && ok "first start" || { bad "first start"; docker logs --tail 15 $N; exit 1; }

# Power cut while running, with api and gateway left empty
docker kill -s KILL $N >/dev/null
on_volume ': > /d/api; : > /d/gateway; ls -l /d/api /d/gateway | sed "s/^/  /"'
t=$(date -u +%Y-%m-%dT%H:%M:%SZ); docker start $N >/dev/null
ready "$t" && ok "starts after a power cut that left api/gateway empty" || { bad "no start after a power cut (empty api)"; docker logs --since "$t" --tail 6 $N; }

# Power cut while running, api still naming the dead daemon
docker kill -s KILL $N >/dev/null
t=$(date -u +%Y-%m-%dT%H:%M:%SZ); docker start $N >/dev/null
ready "$t" && ok "starts after a power cut that left a stale api" || { bad "no start after a power cut (stale api)"; docker logs --since "$t" --tail 6 $N; }

sleep 5
docker exec $N ipfs id >/dev/null 2>&1 && ok "API answers" || bad "API does not answer"
r=$(docker inspect -f '{{.RestartCount}} {{.State.Status}}' $N); [ "$r" = "0 running" ] && ok "running, no restarts" || bad "state: $r"
[ $fail = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $fail
