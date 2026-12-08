// A tiny HTTP/1.1 server on 127.0.0.1 (random port) that stands in for Google and Microsoft in the cloud tests. Each request is
// answered by the test's handler and recorded; every answer closes the connection. Used by ProbeCloud and ProbeFeatures; it never
// reaches the internet.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

sealed class FakeRequest
{
    public string Method, Target, Path, Query;
    public Dictionary<string, string> Headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public byte[] Body = new byte[0];
    public string Text { get { return Encoding.UTF8.GetString(Body); } }
    public string Header(string name) { string v; return Headers.TryGetValue(name, out v) ? v : null; }

    // application/x-www-form-urlencoded body (or the query string) as a dictionary.
    public static Dictionary<string, string> ParseForm(string s)
    {
        var d = new Dictionary<string, string>();
        if (string.IsNullOrEmpty(s)) return d;
        foreach (var part in s.Split('&'))
        {
            if (part.Length == 0) continue;
            int eq = part.IndexOf('=');
            var k = Uri.UnescapeDataString((eq < 0 ? part : part.Substring(0, eq)).Replace('+', ' '));
            var v = eq < 0 ? "" : Uri.UnescapeDataString(part.Substring(eq + 1).Replace('+', ' '));
            d[k] = v;
        }
        return d;
    }
    public Dictionary<string, string> Form() { return ParseForm(Text); }
    public Dictionary<string, string> QueryValues() { return ParseForm(Query); }
}

sealed class FakeResponse
{
    public int Status = 200;
    public string ContentType = "application/json";
    public byte[] Body = new byte[0];
    public Dictionary<string, string> Headers = new Dictionary<string, string>();
    public static FakeResponse Json(int status, string json)
    {
        var r = new FakeResponse();
        r.Status = status;
        r.Body = Encoding.UTF8.GetBytes(json ?? "");
        return r;
    }
}

sealed class FakeHttp : IDisposable
{
    readonly TcpListener listener;
    readonly Thread thread;
    volatile bool stopped;
    public readonly int Port;
    public Func<FakeRequest, FakeResponse> Handler = q => FakeResponse.Json(404, "{}");
    public readonly List<FakeRequest> Requests = new List<FakeRequest>();
    public string Base { get { return "http://127.0.0.1:" + Port; } }

    public FakeHttp()
    {
        listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        thread = new Thread(Loop);
        thread.IsBackground = true;
        thread.Start();
    }

    public List<FakeRequest> Snapshot() { lock (Requests) return new List<FakeRequest>(Requests); }
    public void Clear() { lock (Requests) Requests.Clear(); }

    void Loop()
    {
        while (!stopped)
        {
            TcpClient c;
            try { c = listener.AcceptTcpClient(); } catch { return; }
            var t = new Thread(() => Serve(c));
            t.IsBackground = true;
            t.Start();
        }
    }

    static string ReadLine(Stream s)
    {
        var sb = new StringBuilder();
        while (true)
        {
            int b = s.ReadByte();
            if (b < 0) return sb.Length == 0 ? null : sb.ToString();
            if (b == '\n') return sb.ToString().TrimEnd('\r');
            sb.Append((char)b);
        }
    }

    void Serve(TcpClient c)
    {
        using (c)
        {
            try
            {
                c.ReceiveTimeout = 30000;
                var s = c.GetStream();
                var first = ReadLine(s);
                if (string.IsNullOrEmpty(first)) return;
                var parts = first.Split(' ');
                var q = new FakeRequest();
                q.Method = parts[0];
                q.Target = parts.Length > 1 ? parts[1] : "/";
                int qm = q.Target.IndexOf('?');
                q.Path = qm < 0 ? q.Target : q.Target.Substring(0, qm);
                q.Query = qm < 0 ? "" : q.Target.Substring(qm + 1);
                string line;
                while (!string.IsNullOrEmpty(line = ReadLine(s)))
                {
                    int colon = line.IndexOf(':');
                    if (colon > 0) q.Headers[line.Substring(0, colon).Trim()] = line.Substring(colon + 1).Trim();
                }
                long length;
                if (long.TryParse(q.Header("Content-Length"), out length) && length > 0)
                {
                    var body = new byte[length];
                    int read = 0;
                    while (read < length)
                    {
                        int n = s.Read(body, read, (int)(length - read));
                        if (n <= 0) break;
                        read += n;
                    }
                    q.Body = body;
                }
                lock (Requests) Requests.Add(q);
                FakeResponse r;
                try { r = Handler(q) ?? FakeResponse.Json(500, "{}"); }
                catch (Exception e) { r = FakeResponse.Json(500, "{\"fake\":\"" + e.GetType().Name + "\"}"); }
                if (r.Status < 0) return;   // drop the connection without an answer (network error)
                var head = new StringBuilder();
                head.Append("HTTP/1.1 ").Append(r.Status).Append(' ').Append(r.Status == 200 ? "OK" : "X").Append("\r\n");
                head.Append("Content-Type: ").Append(r.ContentType).Append("\r\n");
                head.Append("Content-Length: ").Append(r.Body.Length).Append("\r\n");
                foreach (var h in r.Headers) head.Append(h.Key).Append(": ").Append(h.Value).Append("\r\n");
                head.Append("Connection: close\r\n\r\n");
                var hb = Encoding.ASCII.GetBytes(head.ToString());
                s.Write(hb, 0, hb.Length);
                s.Write(r.Body, 0, r.Body.Length);
                s.Flush();
            }
            catch (IOException) { }
            catch (SocketException) { }
        }
    }

    public void Dispose()
    {
        stopped = true;
        try { listener.Stop(); } catch { }
    }
}
