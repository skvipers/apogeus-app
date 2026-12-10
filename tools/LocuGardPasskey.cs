using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

// Version-one structures from webauthn.h. Windows owns the assertion until FreeAssertion.
public static class LocuGardPasskey {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct ClientData {
        public uint version, size;
        public IntPtr bytes;
        public string hashAlgorithm;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct ArrayRef { public uint count; public IntPtr items; }
    [StructLayout(LayoutKind.Sequential)]
    struct Options {
        public uint version, timeout;
        public ArrayRef credentials, extensions;
        public uint attachment, userVerification, flags;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Credential {
        public uint version, size;
        public IntPtr id, type;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Assertion {
        public uint version, authSize;
        public IntPtr authData;
        public uint sigSize;
        public IntPtr signature;
        public Credential credential;
        public uint userSize;
        public IntPtr user;
    }
    [DllImport("webauthn.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern int WebAuthNAuthenticatorGetAssertion(IntPtr window, string rp, ref ClientData data,
                                                        ref Options options, out IntPtr assertion);
    [DllImport("webauthn.dll")]
    static extern void WebAuthNFreeAssertion(IntPtr assertion);
    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();

    static string Encode(IntPtr value, uint size) {
        var buffer = new byte[checked((int)size)];
        Marshal.Copy(value, buffer, 0, buffer.Length);
        return Convert.ToBase64String(buffer).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }
    public static Dictionary<string, object> Get(string rp, string clientJson, uint timeout, string[] allowed) {
        var pins = new List<GCHandle>();
        var type = Marshal.StringToHGlobalUni("public-key");
        IntPtr result = IntPtr.Zero;
        try {
            var bytes = Encoding.UTF8.GetBytes(clientJson);
            var dataPin = GCHandle.Alloc(bytes, GCHandleType.Pinned);
            pins.Add(dataPin);
            var data = new ClientData { version = 1, bytes = dataPin.AddrOfPinnedObject(),
                                        size = (uint)bytes.Length, hashAlgorithm = "SHA-256" };
            var options = new Options { version = 1, timeout = timeout, userVerification = 1 }; // REQUIRED
            if (allowed.Length > 0) {
                var ids = new Credential[allowed.Length];
                for (int i = 0; i < ids.Length; i++) {
                    var b64 = allowed[i].Replace('-', '+').Replace('_', '/');
                    var id = Convert.FromBase64String(b64.PadRight((b64.Length + 3) / 4 * 4, '='));
                    var pin = GCHandle.Alloc(id, GCHandleType.Pinned);
                    pins.Add(pin);
                    ids[i] = new Credential { version = 1, size = (uint)id.Length, id = pin.AddrOfPinnedObject(), type = type };
                }
                var array = GCHandle.Alloc(ids, GCHandleType.Pinned);
                pins.Add(array);
                options.credentials = new ArrayRef { count = (uint)ids.Length, items = array.AddrOfPinnedObject() };
            }
            Marshal.ThrowExceptionForHR(WebAuthNAuthenticatorGetAssertion(GetForegroundWindow(), rp, ref data, ref options, out result));
            var signed = (Assertion)Marshal.PtrToStructure(result, typeof(Assertion));
            var rawId = Encode(signed.credential.id, signed.credential.size);
            return new Dictionary<string, object> {
                {"id", rawId}, {"rawId", rawId}, {"type", "public-key"},
                {"response", new Dictionary<string, object> {
                    {"clientDataJSON", Encode(data.bytes, data.size)},
                    {"authenticatorData", Encode(signed.authData, signed.authSize)},
                    {"signature", Encode(signed.signature, signed.sigSize)},
                    {"userHandle", signed.userSize == 0 ? null : Encode(signed.user, signed.userSize)}
                }}
            };
        } finally {
            if (result != IntPtr.Zero) WebAuthNFreeAssertion(result);
            foreach (var pin in pins) pin.Free();
            Marshal.FreeHGlobal(type);
        }
    }
}
