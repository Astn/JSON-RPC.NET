# Server and load generator on separate cores

`TestServer_Console --compare` and `--sweep` run the clients in the server's process, on the server's cores. That is close enough for the raw TCP rows, whose clients use about 17% of the machine. It is not fair to gRPC: `Grpc.Net.Client` needs more CPU than the gRPC server does at 256 calls in flight, so those rows measured the client. This benchmark splits them. The server runs alone on one set of cores, one load generator at a time runs on another, and each row reports how busy the server's cores were.

## Read the CPU column first

A row describes the server only when the server is busy. In the results below, the `h2load` and raw TCP rows keep the server at 81% to 97% of its cores. The rows driven by a .NET client leave it at 41% to 61%, so they describe the client and the round trip.

## Results

Three passes on 2026-12-22: Ryzen 7 7800X3D, server on 4 physical cores, load generator on the other 4, a Linux container on WSL 2, .NET 10.0.16, gRPC for .NET 2.84.0, h2load 1.64.0. Ranges are the low and high of the three passes; [the raw output](results/2026-12-22-7800X3D.txt) has every row.

| Load | Connections × in flight | Calls per second | Server busy |
| --- | --- | ---: | ---: |
| JSON-RPC.Net, one call per HTTP/2 POST, h2load | 32 × 32 | 881 k to 1.14 M | 83% to 92% |
| gRPC unary, h2load | 32 × 32 | 729 k to 936 k | 81% to 90% |
| JSON-RPC.Net, one call per HTTP/2 POST, h2load | 32 × 256 | 913 k to 988 k | 89% to 91% |
| gRPC unary, h2load | 32 × 256 | 759 k to 790 k | 90% to 92% |
| JSON-RPC.Net, pipelined TCP, raw client | 32 × 256 | 9.34 M to 10.3 M | 95% to 97% |
| gRPC bidirectional stream, 255 messages per stream, h2load | 32 × 1 stream | 7.54 M to 8.08 M | 85% to 94% |
| JSON-RPC.Net, one call per HTTP/1.1 POST, `HttpClient` | 32 × 1 | 89.6 k to 110 k | 50% to 59% |
| gRPC unary, `Grpc.Net.Client` | 32 × 1 | 58.3 k to 65.7 k | 42% to 43% |
| gRPC unary, `Grpc.Net.Client` | 32 × 256 | 175 k to 198 k | 41% |
| gRPC bidirectional stream, `Grpc.Net.Client` | 32 × 256 | 455 k to 511 k | 58% to 61% |

## What it does not show

- The methods do almost nothing and the messages are 9 to 60 bytes, so the rows compare protocol overhead. A method that queries a database will hide the difference.
- Everything runs over loopback without TLS. A deployed service usually pays for both a network and TLS.
- The two h2load unary rows send `add(1, 2)` only. The stream and TCP rows send the five calls in rotation.
- h2load and the raw TCP client send prepared bytes and do not decode replies. h2load checks HTTP statuses only, so `run.sh` first verifies one complete unary reply and one complete stream, including `grpc-status`.
- `HttpClient` checks the start of each reply; `Grpc.Net.Client` decodes every unary reply. The two .NET client rows are not the same amount of client work.
- gRPC provides deadlines, cancellation, status codes and generated clients. Raw TCP JSON-RPC provides none of them.

## Running it

It needs Linux with `h2load` (Debian and Ubuntu package `nghttp2-client`), `taskset`, `curl` and `python3`. Give the server and the load generator different physical cores; `lscpu -e=CPU,CORE` shows which logical CPUs share one. Leave the machine otherwise idle.

```sh
dotnet publish benchmarks/SplitLoad -c Release -r linux-x64 --self-contained -o /tmp/splitload
benchmarks/SplitLoad/run.sh /tmp/splitload 0-7 8-15
```

With no cases it runs the ten rows above in about two minutes. A case is `<kind>:<connections>:<in flight>`, for example `grpc:32:256`; the kinds are `grpc`, `grpc-stream`, `rpc-h2`, `rpc-h1`, `rpc-tcp`, `net-grpc`, `net-grpc-stream` and `net-rpc-http1`.
