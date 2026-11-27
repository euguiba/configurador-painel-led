# Servidor DHCP minimo da rede do cabo (usado pelo Armagedon.ps1).
# Da IPs de 192.168.50.10 a .99 para os notebooks ligados no cabo/switch.
# Sem gateway e sem DNS: a internet do PC e dos notebooks continua no Wi-Fi.
# So responde na placa que tem o 192.168.50.1 (nunca na rede da empresa).
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public class ArmLease { public string Mac; public string Ip; public string Nome; public DateTime Visto; }

public static class ArmDhcp {
    static readonly object Trava = new object();
    static Dictionary<string, ArmLease> Leases = new Dictionary<string, ArmLease>();
    static Thread T; static volatile bool Rodando; static UdpClient U;
    public static string Erro = "";
    public static bool Ativo { get { return Rodando && U != null; } }
    static byte[] Servidor = { 192, 168, 50, 1 };
    const int Primeiro = 10, Ultimo = 99;
    static uint Duracao = 8 * 3600;

    public static void Carregar(string mac, string ip, string nome) {
        lock (Trava) { Leases[mac] = new ArmLease { Mac = mac, Ip = ip, Nome = nome, Visto = DateTime.MinValue }; }
    }
    public static ArmLease[] Lista() { lock (Trava) { return new List<ArmLease>(Leases.Values).ToArray(); } }

    public static void Iniciar() {
        if (Rodando) return;
        try {
            U = new UdpClient();
            U.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            U.Client.Bind(new IPEndPoint(new IPAddress(Servidor), 67));
            U.EnableBroadcast = true;
            U.Client.ReceiveTimeout = 1000;
            Erro = ""; Rodando = true;
            T = new Thread(Laco); T.IsBackground = true; T.Start();
        } catch (Exception e) { Erro = e.Message; try { if (U != null) U.Close(); } catch { } U = null; }
    }
    public static void Parar() { Rodando = false; try { if (U != null) U.Close(); } catch { } U = null; }

    static void Laco() {
        while (Rodando) {
            try {
                IPEndPoint de = new IPEndPoint(IPAddress.Any, 0);
                byte[] p = U.Receive(ref de);
                byte[] r = Responder(p);
                if (r != null) U.Send(r, r.Length, new IPEndPoint(IPAddress.Broadcast, 68));
            } catch (SocketException e) {
                if (e.SocketErrorCode == SocketError.TimedOut) continue;
                if (!Rodando) break;
                Erro = e.Message; Rodando = false;
            } catch (Exception e) { Erro = e.Message; }
        }
    }

    // Monta a resposta (OFFER/ACK/NAK) para um pedido; null = nao responder
    public static byte[] Responder(byte[] p) {
        if (p.Length < 240 || p[0] != 1 || p[236] != 99 || p[237] != 130 || p[238] != 83 || p[239] != 99) return null;
        string mac = BitConverter.ToString(p, 28, 6);
        int tipo = 0; byte[] pedido = null; string nome = "";
        for (int i = 240; i < p.Length; ) {
            byte op = p[i]; if (op == 255) break; if (op == 0) { i++; continue; }
            if (i + 1 >= p.Length) break;
            int n = p[i + 1]; if (i + 2 + n > p.Length) break;
            if (op == 53 && n >= 1) tipo = p[i + 2];
            if (op == 50 && n == 4) { pedido = new byte[4]; Array.Copy(p, i + 2, pedido, 0, 4); }
            if (op == 12) nome = Encoding.ASCII.GetString(p, i + 2, n).TrimEnd('\0');
            i += 2 + n;
        }
        if (tipo != 1 && tipo != 3) return null;   // so DISCOVER e REQUEST
        byte[] ciaddr = new byte[4]; Array.Copy(p, 12, ciaddr, 0, 4);
        if (pedido == null && ciaddr[0] != 0) pedido = ciaddr;
        string ip;
        lock (Trava) {
            ArmLease l;
            if (!Leases.TryGetValue(mac, out l)) {
                ip = Livre();
                if (ip == null) return null;
                l = new ArmLease { Mac = mac, Ip = ip };
                Leases[mac] = l;
            }
            ip = l.Ip;
            if (nome != "") l.Nome = nome;
            l.Visto = DateTime.Now;
        }
        byte[] meu = IPAddress.Parse(ip).GetAddressBytes();
        int resposta = 2;   // OFFER
        if (tipo == 3) {
            bool bate = pedido == null || (pedido[0] == meu[0] && pedido[1] == meu[1] && pedido[2] == meu[2] && pedido[3] == meu[3]);
            resposta = bate ? 5 : 6;   // ACK ou NAK
        }
        return Montar(p, resposta == 6 ? new byte[4] : meu, resposta);
    }

    static string Livre() {
        HashSet<string> usados = new HashSet<string>();
        foreach (ArmLease l in Leases.Values) usados.Add(l.Ip);
        for (int i = Primeiro; i <= Ultimo; i++) { string c = "192.168.50." + i; if (!usados.Contains(c)) return c; }
        return null;
    }

    static byte[] Montar(byte[] pedido, byte[] ip, int tipo) {
        byte[] r = new byte[300];
        r[0] = 2; r[1] = pedido[1]; r[2] = pedido[2];
        Array.Copy(pedido, 4, r, 4, 4);      // xid
        Array.Copy(pedido, 10, r, 10, 2);    // flags
        Array.Copy(ip, 0, r, 16, 4);         // yiaddr
        Array.Copy(Servidor, 0, r, 20, 4);   // siaddr
        Array.Copy(pedido, 28, r, 28, 16);   // chaddr
        r[236] = 99; r[237] = 130; r[238] = 83; r[239] = 99;
        int i = 240;
        r[i++] = 53; r[i++] = 1; r[i++] = (byte)tipo;
        r[i++] = 54; r[i++] = 4; Array.Copy(Servidor, 0, r, i, 4); i += 4;
        if (tipo != 6) {
            r[i++] = 51; r[i++] = 4; r[i++] = (byte)(Duracao >> 24); r[i++] = (byte)(Duracao >> 16); r[i++] = (byte)(Duracao >> 8); r[i++] = (byte)Duracao;
            r[i++] = 1; r[i++] = 4; r[i++] = 255; r[i++] = 255; r[i++] = 255; r[i++] = 0;
        }
        r[i++] = 255;
        return r;
    }
}
'@
