using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading.Tasks;
using AustinHarris.JsonRpc;
using AustinHarris.JsonRpc.AspNetCore;
using Google.Protobuf;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Connections;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using TestServer_Console.Proto;

namespace TestServer_Console;

/// <summary>
/// The compare benchmark's server and its .NET clients as separate processes, so each can be pinned to its own cores
/// and the server can also be driven by a load generator that is not .NET. run.sh is the driver.
/// </summary>
public static class SplitLoad
{
    private const int GrpcPort = 5001, TcpPort = 5002, Http1Port = 5003, Http2Port = 5004;
    private const int MessagesPerStream = 255;

    /// <summary>The .NET clients warm for this long before the timed run: two seconds is not enough for the gRPC client.</summary>
    private const double Warm = 4;

    private static readonly byte[] Prefix = Encoding.UTF8.GetBytes("{\"jsonrpc\":\"2.0\",");
    private static byte[][] Requests() => BenchmarkRunner.taskInputs.Select(t => Encoding.UTF8.GetBytes("{\"jsonrpc\":\"2.0\"," + t.Substring(1))).ToArray();

    public static async Task<int> Main(string[] args)
    {
        switch (args.Length > 0 ? args[0] : "")
        {
            case "server": await Serve(); return 0;
            case "bodies": WriteBodies(); return 0;
            case "grpc-unary":
            case "grpc-stream":
            case "tcp":
            case "http1":
                await Client(args[0], int.Parse(args[1]), int.Parse(args[2]), double.Parse(args[3]));
                return 0;
            default:
                Console.Error.WriteLine("usage: SplitLoad server | bodies | (grpc-unary|grpc-stream|tcp|http1) <connections> <in flight> <seconds>");
                return 2;
        }
    }

    private static async Task Serve()
    {
        var service = new CalculatorService();   // registers its methods in the default session
        var builder = WebApplication.CreateBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(k =>
        {
            k.Listen(IPAddress.Loopback, GrpcPort, l => l.Protocols = HttpProtocols.Http2);
            k.Listen(IPAddress.Loopback, TcpPort, l => l.UseConnectionHandler<JsonRpcConnectionHandler>());
            k.Listen(IPAddress.Loopback, Http1Port, l => l.Protocols = HttpProtocols.Http1);
            k.Listen(IPAddress.Loopback, Http2Port, l => l.Protocols = HttpProtocols.Http2);
            k.Limits.Http2.MaxStreamsPerConnection = 256;   // the default of 100 would cap the 256-in-flight rows
        });
        builder.Services.AddJsonRpc();
        builder.Services.AddGrpc();
        var app = builder.Build();
        app.MapJsonRpc("/rpc");
        app.MapGrpcService<GrpcCompare.CalculatorGrpc>();
        await app.StartAsync();
        Console.WriteLine($"ready: .NET {Environment.Version}, {Environment.ProcessorCount} processors, server GC {System.Runtime.GCSettings.IsServerGC}");
        await app.WaitForShutdownAsync();
        GC.KeepAlive(service);
    }

    /// <summary>The request bodies h2load sends: add(1, 2) in each protocol, and the five calls in rotation for one stream.</summary>
    private static void WriteBodies()
    {
        File.WriteAllBytes("add.json", Requests()[0]);
        using (var f = File.Create("add.bin")) Frame(f, new AddRequest { L = 1, R = 2 });
        var calls = new[]
        {
            new Call { Add = new AddRequest { L = 1, R = 2 } },
            new Call { AddInt = new AddIntRequest { L = 1, R = 7 } },
            new Call { NullableFloat = new NullableFloatRequest { A = 1.23f } },
            new Call { Test2 = new DecimalRequest { X = new DecimalValue { Units = 3, Nanos = 456_000_000 } } },
            new Call { StringMe = new StringRequest { X = "Foo" } },
        };
        using (var f = File.Create("stream.bin"))
            for (int i = 0; i < MessagesPerStream; i++) Frame(f, calls[i % calls.Length]);
    }

    /// <summary>One gRPC message: an uncompressed flag byte, a big-endian length, the protobuf bytes.</summary>
    private static void Frame(Stream s, IMessage message)
    {
        var bytes = message.ToByteArray();
        s.Write(new byte[] { 0, (byte)(bytes.Length >> 24), (byte)(bytes.Length >> 16), (byte)(bytes.Length >> 8), (byte)bytes.Length });
        s.Write(bytes);
    }

    private static async Task Client(string kind, int connections, int inFlight, double seconds)
    {
        async Task<(long count, double seconds, CpuUsage cpu)> Run(double s) => kind switch
        {
            "grpc-unary" => await GrpcCompare.UnaryRun(GrpcPort, connections, inFlight, s),
            "grpc-stream" => await GrpcCompare.StreamRun(GrpcPort, connections, inFlight, s),
            "http1" => await KestrelBenchmark.HttpRun($"http://127.0.0.1:{Http1Port}/rpc", Requests(), 1, connections, s),
            _ => KestrelBenchmark.TcpRun(TcpPort, Requests(), connections, s, inFlight, Prefix),
        };
        await Run(Warm);
        var (count, secs, _) = await Run(seconds);
        Console.WriteLine($"RPS {count / secs:F0}");
    }
}
