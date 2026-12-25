# Lo corre Fabri. Cifra la clave de Apple y la guarda como secreto APPLE en theoddxyz/velas-ios.
# Usa la sesion de GitHub que git ya tiene guardada. No muestra ni escribe en disco ninguna clave.
import base64, json, os, re, subprocess, sys, urllib.error, urllib.request
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "_pynacl"))
from nacl.public import PublicKey, SealedBox
API = "https://api.github.com/repos/theoddxyz/velas-ios/actions/secrets"

def cifrar(publica, texto):
    return base64.b64encode(SealedBox(PublicKey(base64.b64decode(publica))).encrypt(texto.encode())).decode()

def pedir(ruta, token, datos=None):
    r = urllib.request.Request(API + ruta, method="PUT" if datos else "GET", data=json.dumps(datos).encode() if datos else None,
        headers={"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json", "User-Agent": "velas"})
    b = urllib.request.urlopen(r, timeout=30).read()
    return json.loads(b) if b else {}

def main():
    d = os.path.join(os.path.expanduser("~"), "claves-apple")
    pem = open(os.path.join(d, "AuthKey_3N5HYAMWY2.p8"), encoding="utf-8-sig").read().strip()
    u = re.search(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", open(os.path.join(d, "LEEME.txt"), encoding="utf-8", errors="ignore").read())
    if not u: sys.exit("Falta el emisor en LEEME.txt. No guarde nada.")
    c = subprocess.run(["git", "credential", "fill"], input="protocol=https\nhost=github.com\nusername=theoddxyz\n\n", capture_output=True, text=True).stdout
    t = re.search(r"^password=(.+)$", c, re.M)
    if not t: sys.exit("Git no tiene guardada la sesion de GitHub. No guarde nada.")
    t = t.group(1).strip()
    try:
        k = pedir("/public-key", t)
        pedir("/APPLE", t, {"encrypted_value": cifrar(k["key"], pem + "\n" + u.group(0)), "key_id": k["key_id"]})
        print("LISTO: guardada en GitHub." if any(s["name"] == "APPLE" for s in pedir("", t)["secrets"]) else "GitHub no la muestra en la lista.")
    except urllib.error.HTTPError as e:
        sys.exit(f"GitHub contesto error {e.code}. No quedo guardada.")

if __name__ == "__main__": main()
