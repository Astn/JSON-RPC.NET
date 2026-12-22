#!/bin/bash
# run.sh <app dir> <server cpus> <load cpus> [case ...]
#
# Runs the SplitLoad server on one set of cores and one load generator at a time on another, and prints calls per
# second, the server's CPU use and its CPU time per call. Linux; needs taskset, curl, python3 and h2load (nghttp2-client).
# <app dir> is a `dotnet publish` output; CPU lists are in taskset's form ("0-7"). See README.md for the cases.
set -u
APP=$(realpath "$1"); SERVER=$2; LOAD=$3; shift 3
CASES=("$@")
[ ${#CASES[@]} -eq 0 ] && CASES=(rpc-h2:32:32 grpc:32:32 rpc-h2:32:256 grpc:32:256 rpc-tcp:32:256 grpc-stream:32:1
                                 net-rpc-http1:32:1 net-grpc:32:1 net-grpc:32:256 net-grpc-stream:32:256)
BASE=http://127.0.0.1
GRPC=(-H te:trailers -H content-type:application/grpc)
JSON=(-H content-type:application/json)

cpus() { python3 -c "import sys;print(sum(int(p.split('-')[-1])-int(p.split('-')[0])+1 for p in sys.argv[1].split(',')))" "$1"; }
SN=$(cpus "$SERVER"); LN=$(cpus "$LOAD")
WORK=$(mktemp -d); cd "$WORK" || exit 1
"$APP/SplitLoad" bodies || exit 1
taskset -c "$SERVER" "$APP/SplitLoad" server > server.log 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 100); do grep -q ready server.log && break; sleep 0.1; done
cat server.log; grep -q ready server.log || exit 1

# h2load counts HTTP statuses only, so check first that the server answers completely and correctly.
curl -sf --http2-prior-knowledge -D unary.txt -o unary.out "${GRPC[@]}" --data-binary @add.bin $BASE:5001/calculator.Calculator/Add
curl -sf --http2-prior-knowledge -D stream.txt -o stream.out "${GRPC[@]}" --data-binary @stream.bin $BASE:5001/calculator.Calculator/Stream
grep -q "grpc-status: 0" unary.txt && grep -q "grpc-status: 0" stream.txt || { echo "gRPC probe failed"; exit 1; }
python3 - <<'PY' || exit 1
import struct
def messages(path):
    b, i, out = open(path, "rb").read(), 0, []
    while i < len(b):
        n = struct.unpack(">I", b[i + 1:i + 5])[0]; out.append(b[i + 5:i + 5 + n].hex()); i += 5 + n
    return out
assert messages("unary.out") == ["090000000000000840"], "gRPC add"
five = ["0a09090000000000000840", "12020808", "1a050da4709d3f", "22090a0708031500022e1b", "2a050a03466f6f"]
assert messages("stream.out") == five * 51, "gRPC stream"
PY
for port in 5003 5004; do
  v2=(); [ $port = 5004 ] && v2=(--http2-prior-knowledge)
  [ "$(curl -sf "${v2[@]}" "${JSON[@]}" --data-binary @add.json $BASE:$port/rpc)" = '{"jsonrpc":"2.0","result":3.0,"id":1}' ] || { echo "JSON-RPC probe failed on $port"; exit 1; }
done
echo "probes passed: every reply complete and correct"

ticks() { awk '{print $14 + $15}' /proc/$PID/stat; }
sample() { sleep "$1"; local a; a=$(ticks); sleep 3; echo $(( $(ticks) - a )) > cpu; }   # 3 s inside the timed window; 100 ticks a second
report() { python3 -c "
import sys
name, rps, ticks, cores = sys.argv[1], float(sys.argv[2] or 0), float(sys.argv[3]), int(sys.argv[4])
used = ticks / 300
print(f'{name:58s} {rps:>12,.0f}/s   server {100 * used / cores:3.0f}% busy   {used / rps * 1e6 if rps else 0:6.2f} us of server CPU per call', flush=True)" "$1" "$2" "$(cat cpu)" "$SN"; }
threads() { [ "$1" -lt "$LN" ] && echo "$1" || echo "$LN"; }
load() {   # name, calls per request, connections, streams per connection, h2load arguments
  local name=$1 calls=$2 c=$3 m=$4; shift 4
  sample 3.5 & local s=$!
  taskset -c "$LOAD" h2load -D 4 --warm-up-time 3 -t "$(threads "$c")" -c "$c" -m "$m" "$@" > out 2>&1; wait $s
  grep -q " 0 failed, 0 errored" out || { echo "$name: h2load reported failures"; grep requests: out; }
  report "$name" "$(python3 -c "import re,sys;m=re.search(r', ([0-9.]+) req/s',open('out').read());print(float(m.group(1))*$calls if m else 0)")"
}
net() {   # name, client arguments
  local name=$1; shift
  sample 6 & local s=$!
  taskset -c "$LOAD" "$APP/SplitLoad" "$@" 5 > out 2>&1; wait $s
  grep -q RPS out || { echo "$name: client failed"; tail -3 out; }
  report "$name" "$(awk '/^RPS/{print $2}' out)"
}

# Warm every path the h2load rows use before timing anything.
for w in "5001/calculator.Calculator/Add add.bin" "5001/calculator.Calculator/Stream stream.bin"; do
  set -- $w; taskset -c "$LOAD" h2load -D 4 -t "$(threads 8)" -c 8 -m 8 -d "$2" "${GRPC[@]}" "$BASE:$1" > /dev/null; done
taskset -c "$LOAD" h2load -D 4 -t "$(threads 8)" -c 8 -m 32 -d add.json "${JSON[@]}" $BASE:5004/rpc > /dev/null

for case in "${CASES[@]}"; do
  IFS=: read -r kind c m <<< "$case"
  case $kind in
    grpc)            load "gRPC unary, h2load, $c x $m" 1 "$c" "$m" -d add.bin "${GRPC[@]}" $BASE:5001/calculator.Calculator/Add ;;
    grpc-stream)     load "gRPC stream of 255 messages, h2load, $c x $m" 255 "$c" "$m" -d stream.bin "${GRPC[@]}" $BASE:5001/calculator.Calculator/Stream ;;
    rpc-h2)          load "JSON-RPC, one call per HTTP/2 POST, h2load, $c x $m" 1 "$c" "$m" -d add.json "${JSON[@]}" $BASE:5004/rpc ;;
    rpc-h1)          load "JSON-RPC, one call per HTTP/1.1 POST, h2load, $c x $m" 1 "$c" "$m" --h1 -d add.json "${JSON[@]}" $BASE:5003/rpc ;;
    rpc-tcp)         net "JSON-RPC, pipelined TCP, raw client, $c x $m" tcp "$c" "$m" ;;
    net-rpc-http1)   net "JSON-RPC, one call per HTTP/1.1 POST, HttpClient, $c x 1" http1 "$c" 1 ;;
    net-grpc)        net "gRPC unary, Grpc.Net.Client, $c x $m" grpc-unary "$c" "$m" ;;
    net-grpc-stream) net "gRPC stream, Grpc.Net.Client, $c x $m" grpc-stream "$c" "$m" ;;
    *) echo "unknown case: $case"; exit 2 ;;
  esac
done
