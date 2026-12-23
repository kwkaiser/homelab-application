ln -sf xtables-nft-multi /sbin/iptables
ln -sf xtables-nft-multi /sbin/ip6tables
dockerd-entrypoint.sh \
  --default-address-pool base=10.200.0.0/16,size=24 \
  --log-driver json-file \
  --log-opt max-size=10m \
  --log-opt max-file=3 &
pid=$!
cleaner=
trap 'kill -TERM $pid $cleaner 2>/dev/null' TERM INT
prune() {
  docker container prune -f
  docker image prune -f
  docker network prune -f
  now=$(date +%s)
  for volume in $(docker volume ls -q --filter dangling=true); do
    case "$volume" in
      GITEA-ACTIONS-TASK-*) ;;
      *) continue ;;
    esac
    created=$(docker volume inspect -f '{{.CreatedAt}}' "$volume" 2>/dev/null) || continue
    created=${created%Z}
    created=$(date -u -D '%Y-%m-%dT%H:%M:%S' -d "$created" +%s 2>/dev/null) || continue
    [ $((now - created)) -ge 3600 ] || continue
    docker volume rm "$volume" >/dev/null 2>&1 || true
  done
}
until docker info >/dev/null 2>&1; do
  kill -0 $pid 2>/dev/null || exit 1
  sleep 1
done
prune
(while sleep 21600; do prune; done) &
cleaner=$!
wait $pid
wait $pid
