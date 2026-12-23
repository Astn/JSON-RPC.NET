# JSON-RPC.Net

![Build Master](https://github.com/Astn/JSON-RPC.NET/workflows/Build%20Master/badge.svg) ![NuGet](https://img.shields.io/nuget/v/AustinHarris.JsonRpc)

**Turn your .NET methods into an API that any language can call.**

JSON-RPC.Net is a fast, MIT-licensed [JSON-RPC 2.0](https://www.jsonrpc.org/specification) server library. You register an ordinary C# method, and clients call it by name with a small JSON message over HTTP, TCP, a named pipe or a connection you already have.

```csharp
ServiceBinder.BindMethod("greet", (string who) => "hello " + who);
```

A client sends the first line and gets the second one back:

```json
{"jsonrpc":"2.0","method":"greet","params":["Ada"],"id":1}
{"jsonrpc":"2.0","result":"hello Ada","id":1}
```

[Get started](#getting-started) · [Documentation](https://astn.github.io/JSON-RPC.NET/) · [Benchmarks](docs/benchmarks.md) · [NuGet](https://www.nuget.org/packages/AustinHarris.JsonRpc) · [Upgrade from 1.x](docs/upgrading.md)

## Why use it

- **Ship an API in minutes.** One line or one attribute exposes a method. There are no controllers, schema files or generated code to maintain.
- **Reach any client.** If it can send JSON, it can call your service: a script, a web page, a mobile app or another backend.
- **Host it anywhere.** The same service runs in ASP.NET Core, behind a raw socket or named pipe, inside a desktop app, or in the browser with Blazor WebAssembly.
- **Get more from each server.** It answered 18.5 M calls per second over TCP on one 32-core machine, and about 15× as many as the fastest StreamJsonRpc setup in a side-by-side test. [See the numbers](#benchmarks).
- **Start from safe defaults.** Unexpected exception details stay on the server, and oversized or deeply nested requests are rejected.
- **Keep your JSON library.** The core needs none. Add Json.NET or System.Text.Json when you want their converters and options.

## Is it a good fit?

| You want to | Use |
| --- | --- |
| Call .NET code from other languages without generating clients | **JSON-RPC.Net** |
| Handle a high volume of small calls, batched or pipelined | **JSON-RPC.Net** |
| Add a local control channel to a desktop app, service or tool | **JSON-RPC.Net** |
| Give each plugin or tenant its own set of methods | **JSON-RPC.Net**, with [sessions](#sessions-and-context) |
| Call back from server to client, or use .NET client proxies | [StreamJsonRpc](https://www.nuget.org/packages/StreamJsonRpc) |
| Share typed contracts, generate clients or stream results | [gRPC for .NET](https://learn.microsoft.com/aspnet/core/grpc/) |
| Publish a resource-style web API with OpenAPI and HTTP caching | [ASP.NET Core minimal APIs](https://learn.microsoft.com/aspnet/core/fundamentals/minimal-apis) |
| Publish with trimming or Native AOT | Not supported yet; see [Requirements](#requirements) |

JSON-RPC.Net is the **server** side only; it does not include a client library.

## Getting started

This is a complete server in one file. With the .NET 10 SDK or later, save it as `server.cs`:

```csharp
#:sdk Microsoft.NET.Sdk.Web
#:package AustinHarris.JsonRpc.AspNetCore@2.0.2

using AustinHarris.JsonRpc;
using AustinHarris.JsonRpc.AspNetCore;

ServiceBinder.BindMethod("add", (double l, double r) => l + r);
ServiceBinder.BindMethod("greet", (string who) => "hello " + who);

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddJsonRpc();

var app = builder.Build();
app.MapJsonRpc("/rpc");
app.Run();
```

Run `dotnet run server.cs -- --urls http://127.0.0.1:5077`, then call it from another terminal:

```bash
curl -s -X POST http://127.0.0.1:5077/rpc -H "Content-Type: application/json" -d '{"jsonrpc":"2.0","method":"add","params":[1,2],"id":1}'
```

```json
{"jsonrpc":"2.0","result":3.0,"id":1}
```

A request without an `id` is a notification and gets no response; a batch is an array of requests and gets an array of responses, omitting notifications. On .NET 8, put the same C# code in an ASP.NET Core `Program.cs`, remove the two `#:` lines, and run `dotnet add package AustinHarris.JsonRpc.AspNetCore`.

### Calling the core directly

If your transport already gives you a JSON document, you can call the processor yourself. The byte overload is the native path; the string overload is convenient when the document is already a string.

```csharp
using System.Buffers;
using System.Text;
using AustinHarris.JsonRpc;

ServiceBinder.BindMethod("add", (int l, int r) => l + r);
var output = new ArrayBufferWriter<byte>();
JsonRpcProcessor.Process(Handler.DefaultSessionId(),
    """{"method":"add","params":[2,3],"id":3}"""u8, output);
Console.WriteLine(Encoding.UTF8.GetString(output.WrittenSpan));
```

The processor does not open a listener or choose framing. A host that reads several documents from one stream can use `JsonFramer`; [the embedded host sample](samples/EmbeddedHost) shows a complete pipe host. The [reference](docs/reference.md#in-process-strings-or-bytes) covers buffer ownership, cancellation and deadlines.

## Packages

Start with the ASP.NET Core package for a web service, or the core package if you bring your own transport. All four share one version number.

```bash
dotnet add package AustinHarris.JsonRpc.AspNetCore
```

| Package | Choose it for |
| --- | --- |
| [`AustinHarris.JsonRpc`](https://www.nuget.org/packages/AustinHarris.JsonRpc) | The core server: a JSON request in, a JSON response out, with a built-in serializer. |
| [`AustinHarris.JsonRpc.AspNetCore`](https://www.nuget.org/packages/AustinHarris.JsonRpc.AspNetCore) | HTTP or raw connections hosted by Kestrel, plus dependency injection. |
| [`AustinHarris.JsonRpc.Newtonsoft`](https://www.nuget.org/packages/AustinHarris.JsonRpc.Newtonsoft) | Json.NET settings, converters, attributes or lenient input. |
| [`AustinHarris.JsonRpc.SystemTextJson`](https://www.nuget.org/packages/AustinHarris.JsonRpc.SystemTextJson) | System.Text.Json options and converters. |

## Benchmarks

Both servers answered the same five small calls over TCP on the same 32-core machine, with 256 calls in flight on each of 32 connections:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="benchmarks/charts/compare-streamjsonrpc-dark.svg">
  <img alt="JSON-RPC.Net vs StreamJsonRpc at 32 connections: low-to-high intervals on a log axis, grouped by library" src="benchmarks/charts/compare-streamjsonrpc.svg">
</picture>

<!-- benchmarks:compare -->
| Library and path | RPC/s |
| --- | ---: |
| JSON-RPC.Net over Kestrel TCP, raw documents | 16.4 M to 16.8 M |
| StreamJsonRpc over Kestrel TCP, newline framing, System.Text.Json formatter | 847 k to 879 k |
| StreamJsonRpc over Kestrel TCP, `Content-Length` framing, System.Text.Json formatter | 1.06 M to 1.15 M |
| StreamJsonRpc over Kestrel TCP, `Content-Length` framing, Json.NET formatter (its default) | 560 k to 583 k |

<!-- /benchmarks:compare -->

What that means for your service:

- **How you send calls matters most.** One call per HTTP/1.1 request measured 156 k to 162 k calls per second. Sending 100 calls in each request measured 14.4 M to 14.8 M, and pipelined TCP reached 18.5 M.
- **Against gRPC for .NET, the lead is modest.** In a separate desktop test, JSON-RPC.Net was about 20% ahead for single calls over HTTP/2 and about 30% ahead with many calls per connection.
- **Upgrading from 1.x pays off.** The same string API ran 6.0× as fast as 1.2.3, and the new byte API 24.3×.

These tests use tiny messages and methods that do almost no work, over loopback, so they show the library's overhead and not what your application will reach. [The benchmarks page](docs/benchmarks.md) has every result, the method and its limits, and the [explorer](https://astn.github.io/JSON-RPC.NET/benchmarks/charts/explorer.html) lets you dig into the data.

## Defining methods

A delegate is enough for a small API, as the first example shows. When methods belong together, mark members of a class with `[JsonRpcMethod]`:

```csharp
public class CalculatorService : JsonRpcService
{
    [JsonRpcMethod]
    private double add(double l, double r) => l + r;

    [JsonRpcMethod("multiply")]
    public int Multiply(int l, int r) => l * r;
}
```

Constructing `CalculatorService` registers it in the default session; keep that instance alive. The attribute makes even a `private` method callable by a client, so review every annotated member as part of your public API. Parameters can be positional or named, and optional defaults work for either. One service instance may handle concurrent requests, so shared state needs to be thread-safe. If you prefer to make the wire contract explicit, `ServiceBinder.BindInterface<T>` can expose methods through an interface tree. The [binding reference](docs/reference.md#defining-methods) has the registration rules, names, lifetimes and interface options.

## Hosting

Choose a host for the boundary you already have:

| Boundary | Start here |
| --- | --- |
| ASP.NET Core HTTP | `app.MapJsonRpc("/rpc")`; add authentication and authorization as usual. Enable async methods for cooperative request timeouts. [Hosting options](AustinHarris.JsonRpc.AspNetCore/README.md). |
| Raw TCP, Unix socket or named pipe in Kestrel | `JsonRpcConnectionHandler` reads consecutive JSON documents. Clients must frame complete JSON replies themselves. [Connection setup](docs/reference.md#kestrel-raw-connections-tcp-unix-socket-named-pipe). |
| A transport you own | Pass request bytes and an output writer to `JsonRpcProcessor`; the [embedded examples](samples/EmbeddedHost) show HTTP without ASP.NET Core, a newline-delimited pipe and a UI thread. |
| Blazor WebAssembly | Call the processor from browser interop; [WasmHost](samples/WasmHost/README.md) runs the same service in a browser. |

The core leaves transport policy to the host. A raw Kestrel connection does not run HTTP middleware, so it needs authentication and limits at the listener or in front of it. [Hosting details](docs/reference.md#hosting) cover framing, service lifetimes and cancellation.

## Asynchronous methods and cancellation

Methods may return `Task`, `Task<T>`, `ValueTask` or `ValueTask<T>`. Use `ProcessAsync` to await them. In the ASP.NET Core host, set `builder.Services.AddJsonRpc(o => o.EnableAsyncMethods = true)`; the default host uses the synchronous path. The older `Task<string> Process(...)` compatibility overload schedules synchronous work and does not await an async method.

```csharp
[JsonRpcMethod("lookup")]
public async Task<Item> Lookup(int id, [JsonRpcCancellation] CancellationToken cancellationToken)
    => await repository.FindAsync(id, cancellationToken).ConfigureAwait(false);
```

Cancellation is cooperative. The processor waits for a running method to finish, even after its token fires, and cannot undo effects the method has already made. A host sets the deadline; the processor has none of its own. By default, ambient RPC context is available until the first real `await`. Capture what you need before it, or opt a method into `RpcContextFlow.Flow` if its accessors must work afterward. Flow has an allocation cost measured in the [async benchmark](docs/benchmarks.md#async-processasync-awaited-workers). The [async reference](docs/reference.md#asynchronous-methods-and-cancellation) covers ownership of buffers and the exact cancellation rules.

## Errors

Throw `JsonRpcException(code, message, data)` for an error your client should see. Binding failures use `-32602`, a missing method uses `-32601`, and an unhandled method failure becomes `-32603`.

### Exception disclosure

By default, an unhandled exception sends `-32603 Internal Error` with `data: null`: its type and message stay on the server. `Config.IncludeExceptionDetails = true` includes exception details for trusted development clients. Application-authored `JsonRpcException` data is sent as supplied. The [error reference](docs/reference.md#errors) lists the structured error data and the per-session hooks for reshaping responses.

## Sessions and context

A session is a named method table with its own serializer and handlers. The default session is enough for an application that owns its process. A plugin or multi-tenant host can bind its own session, route calls to it, and destroy it when the tenant or connection goes away. A session ID chooses methods; it does not authorize a caller. Requests for an unknown session answer “method not found” without creating one. See the [session reference](docs/reference.md#sessions-and-context) for registration and lifetime rules.

The host may pass a context object with each call. Under ASP.NET Core it is an `HttpContext` or `ConnectionContext`; a method reads it with `Handler.RpcContext()`. Capture it before the first `await` unless context flow is enabled.

### The request id

A method can read the request's `id` through `Handler.RpcRequestId()` or `JsonRpcContext.CurrentRequestId()` when it needs to correlate work. The [request-id reference](docs/reference.md#the-request-id) covers string, integer, null and notification IDs, including the borrowed raw-byte accessor.

## Configuration

The built-in serializer is ready to use. Choose Json.NET or System.Text.Json when your application needs their converters or options; test client-visible requests before switching because accepted values and supported CLR types differ. A serializer can be selected per call, per session or for the process. The `jsonrpc` version policy and limits are also configurable. By default the core accepts documents up to 4 MiB and batches up to 1024 entries. [Configuration details](docs/reference.md#configuration) lists the scopes and constructors, and the [serializer guide](docs/serializers.md) describes the wire behavior.

### Nesting depth

Every serializer defaults to a maximum JSON depth of 64. The Kestrel host also limits bytes while receiving, before the core sees them. [Limits and error behavior](docs/reference.md#limits) explains which bound applies first.

## Security

The library redacts unexpected exceptions, rejects oversized documents and batches, and does not create a session for an unknown session ID. Every `[JsonRpcMethod]` is exposed regardless of C# visibility. One service instance can serve concurrent calls.

The host owns authentication, authorization, TLS, rate limiting, logging and deadlines. On HTTP, use ASP.NET Core middleware and endpoint metadata; raw connections need equivalent controls at the listener. A session ID is routing, not a permission check. The [security reference](docs/reference.md#security) gives the defaults and boundaries in detail.

## Requirements

The core and both serializer packages target `netstandard2.0`, `netstandard2.1`, `net8.0` and `net10.0`. The ASP.NET Core package targets `net8.0` and `net10.0`. A .NET 11 application uses the `net10.0` assets. CI tests .NET 8, .NET 10 and .NET 11 on Windows and Linux; the other runtimes can load the `netstandard` assets but are outside that test matrix.

The reflection binder is not supported under trimming or Native AOT. A trimmed application can lose bound methods. The WebAssembly sample runs in its documented interpreter and AOT configurations, which do not validate `PublishTrimmed` or `PublishAot` for the library. [Versioning and support](#versioning-and-support) has the release policy.

## Upgrading from 1.x

Most 1.x services run unchanged. [Upgrading from 1.x](docs/upgrading.md) lists the changes that break the build, the changes clients will see on the wire and the behaviour changes inside your server. Read the first list before you build and the second before you deploy next to existing clients. [CHANGELOG.md](CHANGELOG.md) is the record of every change per version.

## Versioning and support

The four 2.x packages are released together at one version; use matching versions. Public API and documented wire behavior follow [Semantic Versioning](https://semver.org/). There is no fixed release cadence. A preview (`2.0.0-preview.N`) is tested but may change API before the stable release it precedes; 1.x receives no further releases.

Obsolete members warn with a `JSONRPC0xxx` diagnostic and a link to the [replacement](docs/obsoletions.md). They remain warnings through 2.x and are removed in the next major version. [CHANGELOG.md](CHANGELOG.md) records changes. Report vulnerabilities privately through [SECURITY.md](SECURITY.md); use [GitHub issues](https://github.com/Astn/JSON-RPC.NET/issues) for questions and bugs.

CI tests .NET 8, .NET 10 and .NET 11 on Windows and Linux. Other runtimes can load the `netstandard` assets but are outside that test matrix. Microsoft ended support for .NET 8 on 2026-11-10; the `net8.0` assets stay, and stay tested, through 2.x. Trimming and Native AOT remain unsupported until the reflection binder is annotated and validated in CI, planned alongside a source generator for 2.8; a trimmed host today can lose bound methods.

## Building

Use the .NET 11 SDK pinned in `global.json`, and the .NET 8 and .NET 10 runtimes for the tests on those targets:

```
dotnet build AustinHarris.JsonRpc.sln
dotnet test AustinHarris.JsonRpcTestN
```

The suite runs protocol cases across the built-in, Json.NET and System.Text.Json serializers, plus parser, dispatch, version-policy and Kestrel tests, on all three runtimes. [CONTRIBUTING.md](CONTRIBUTING.md) lists the checks a change has to pass. A Release build of a package project writes its NuGet package under `bin/Release/`. The WebAssembly sample builds without `wasm-tools`; add that workload for AOT.

### Charts

The benchmark tables and charts are generated from [benchmarks/charts/benchmarks.json](benchmarks/charts/benchmarks.json). `python benchmarks/charts/render.py --check` verifies that the published figures and generated assets agree. [The benchmark guide](benchmarks/hf/README.md#republishing) describes the publish, fetch and rendering steps.

## License

MIT. See [LICENSE](LICENSE). The built-in serializer's tokenizer is a C# port of [jsmn](https://github.com/zserge/jsmn), copyright Serge A. Zaitsev, under the MIT license; its notice is in [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt), which also ships in the `AustinHarris.JsonRpc` package.
