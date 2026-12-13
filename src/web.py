#!/usr/bin/env python3
"""Despachante web do ARA 369 (documentado).

Assembly x86-64 puro não tem sockets portáveis sem reinventar a pilha
de rede; por isso este despachante mínimo em Python escuta em
127.0.0.1:3690 e só entrega respostas do núcleo Assembly
(bin/ara369): a página HTML vem de `ara369 pagina` e cada rota
/api/* chama `ara369 json ...`. Nenhuma conta de Kalman é feita aqui:
o Python valida parâmetros, repassa ao binário e devolve o stdout.
"""
import json
import math
import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

RAIZ = os.environ.get(
    "ARA369_HOME",
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
)
BIN = os.path.join(RAIZ, "bin", "ara369")


def roda_binario(args):
    """Executa o núcleo Assembly e devolve (codigo, stdout)."""
    proc = subprocess.run(
        [BIN] + args, capture_output=True, text=True, timeout=30,
    )
    return proc.returncode, proc.stdout


def numero(qs, nome, padrao=None):
    valores = qs.get(nome)
    if not valores:
        if padrao is None:
            raise ValueError(f"parâmetro {nome} é obrigatório")
        return padrao
    try:
        valor = float(valores[0])
    except ValueError:
        raise ValueError(f"parâmetro {nome} deve ser número")
    if not math.isfinite(valor):
        raise ValueError(f"parâmetro {nome} deve ser finito")
    return valor


def inteiro(qs, nome, padrao):
    valores = qs.get(nome)
    if not valores:
        return padrao
    try:
        return int(valores[0])
    except ValueError:
        raise ValueError(f"parâmetro {nome} deve ser inteiro")


class Manipulador(BaseHTTPRequestHandler):
    server_version = "ARA369/1.0"

    def log_message(self, formato, *args):  # silêncio no terminal
        pass

    def responde(self, codigo, corpo, tipo="application/json; charset=utf-8"):
        dados = corpo.encode("utf-8") if isinstance(corpo, str) else corpo
        self.send_response(codigo)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(dados)))
        self.end_headers()
        self.wfile.write(dados)

    def erro(self, codigo, mensagem):
        self.responde(codigo, json.dumps({"erro": mensagem}, ensure_ascii=False))

    def do_GET(self):
        url = urlparse(self.path)
        qs = parse_qs(url.query)
        try:
            if url.path == "/":
                codigo, saida = roda_binario(["pagina"])
                if codigo != 0:
                    return self.erro(500, "núcleo Assembly falhou ao gerar a página")
                return self.responde(200, saida, "text/html; charset=utf-8")
            if url.path == "/api/resumo":
                return self.json_do_binario(["json", "resumo"])
            if url.path == "/api/passo":
                x = numero(qs, "x", 0.0)
                p = numero(qs, "P", 1.0)
                q = numero(qs, "q", 0.0)
                z = numero(qs, "z")
                r = numero(qs, "r", 1.0)
                if p < 0 or q < 0 or r <= 0:
                    raise ValueError("domínio: P>=0, q>=0, r>0")
                return self.json_do_binario(
                    ["json", "passo", repr(x), repr(p), repr(q), repr(z), repr(r)])
            if url.path == "/api/riccati":
                q = numero(qs, "q")
                r = numero(qs, "r")
                if q < 0 or r <= 0:
                    raise ValueError("domínio: q>=0, r>0")
                return self.json_do_binario(["json", "riccati", repr(q), repr(r)])
            if url.path == "/api/cv":
                n = inteiro(qs, "n", 60)
                seed = inteiro(qs, "seed", 369)
                if not 2 <= n <= 512:
                    raise ValueError("n deve estar entre 2 e 512")
                return self.json_do_binario(["json", "cv", str(n), str(seed)])
            if url.path == "/api/simula":
                n = inteiro(qs, "n", 200)
                seed = inteiro(qs, "seed", 42)
                if not 2 <= n <= 512:
                    raise ValueError("n deve estar entre 2 e 512")
                return self.json_do_binario(["json", "simula", str(n), str(seed)])
            return self.erro(404, f"rota desconhecida: {url.path}")
        except ValueError as exc:
            return self.erro(400, str(exc))
        except subprocess.TimeoutExpired:
            return self.erro(500, "núcleo Assembly demorou demais")

    def json_do_binario(self, args):
        codigo, saida = roda_binario(args)
        if codigo != 0:
            return self.erro(400, "parâmetros rejeitados pelo núcleo Assembly")
        return self.responde(200, saida)

    def _metodo_nao_permitido(self):
        self.erro(405, "método não permitido; use GET")

    do_POST = _metodo_nao_permitido
    do_PUT = _metodo_nao_permitido
    do_DELETE = _metodo_nao_permitido
    do_PATCH = _metodo_nao_permitido


def main():
    porta = int(sys.argv[1]) if len(sys.argv) > 1 else 3690
    servidor = ThreadingHTTPServer(("127.0.0.1", porta), Manipulador)
    print(f"ARA 369 em http://127.0.0.1:{porta}/ (Ctrl+C para parar)", flush=True)
    try:
        servidor.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
