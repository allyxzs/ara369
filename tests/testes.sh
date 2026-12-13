#!/bin/sh
# Testes de integração do ARA 369 (além dos 76 testes internos do núcleo).
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$DIR"
falhas=0
ok() { echo "ok - $1"; }
falha() { echo "FALHA - $1"; falhas=$((falhas + 1)); }

# versão
v=$(./bin/ara369 --version)
[ "$v" = "ARA 369 1.0.0" ] && ok "--version" || falha "--version ($v)"

# demo determinística
./bin/ara369 demo > /tmp/ara369-demo1.txt
./bin/ara369 demo > /tmp/ara369-demo2.txt
cmp -s /tmp/ara369-demo1.txt /tmp/ara369-demo2.txt \
  && ok "demo determinística (byte a byte)" || falha "demo determinística"
grep -q "RMSE suavizado (RTS)=0.145036" /tmp/ara369-demo1.txt \
  && ok "demo contém RMSE do RTS" || falha "demo contém RMSE do RTS"

# grafico byte a byte
./bin/ara369 grafico > /tmp/ara369-grafico.svg
cmp -s /tmp/ara369-grafico.svg assets/grafico.svg \
  && ok "grafico.svg regenera byte a byte" || falha "grafico.svg byte a byte"

# passo e riccati com âncoras
./bin/ara369 passo 0 1 0 2 1 | grep -q "K=0.500000" \
  && ok "passo: K=0.5" || falha "passo: K=0.5"
./bin/ara369 riccati 1 1 | grep -q "1.6180339887" \
  && ok "riccati q=r=1: razão áurea" || falha "riccati razão áurea"
./bin/ara369 cv 60 369 | grep -q "velocidade=1.580708" \
  && ok "cv: velocidade final" || falha "cv: velocidade final"
./bin/ara369 simula 200 42 | grep -q "x=3.074633" \
  && ok "simula: x final" || falha "simula: x final"

# erros retornam código != 0
if ./bin/ara369 passo 0 1 0 2 0 >/dev/null 2>&1; then
  falha "passo com r=0 deveria falhar"
else
  ok "passo com r=0 falha"
fi
if ./bin/ara369 comando-que-nao-existe >/dev/null 2>&1; then
  falha "comando desconhecido deveria falhar"
else
  ok "comando desconhecido falha"
fi

# JSON válido e com âncoras
./bin/ara369 json resumo > /tmp/ara369-resumo.json
./bin/ara369 json cv 60 369 > /tmp/ara369-cv.json
python3 - <<'PY' && ok "JSON resumo/cv com âncoras" || falha "JSON resumo/cv"
import json
r = json.load(open("/tmp/ara369-resumo.json"))
assert abs(r["riccati_q001_r1"]["K"] - 0.0951249220) < 1e-9
assert abs(r["cv"]["rmse_suavizado"] - 0.145036) < 1e-6
c = json.load(open("/tmp/ara369-cv.json"))
assert len(c["filtrado"]) == 60 and len(c["suavizado"]) == 60
assert abs(c["velocidade_final"] - 1.580708) < 1e-6
PY

# web: 200/400/404/405 só em 127.0.0.1 (porta alternativa de teste)
PORTA=13690
./bin/ara369 serve --port $PORTA > /tmp/ara369-web.log 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT INT TERM
python3 - <<'PY' && ok "web 200/400/404/405" || falha "web 200/400/404/405"
import time, urllib.request, urllib.error
base = "http://127.0.0.1:13690"
for _ in range(50):
    try:
        urllib.request.urlopen(base + "/api/resumo", timeout=2)
        break
    except Exception:
        time.sleep(0.2)
def codigo(url, metodo="GET"):
    req = urllib.request.Request(base + url, method=metodo)
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, resp.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8")
c, corpo = codigo("/")
assert c == 200 and "ARA 369" in corpo, (c, corpo[:80])
c, corpo = codigo("/api/passo?x=0&P=1&q=0&z=2&r=1")
assert c == 200 and '"K": 0.500000' in corpo, (c, corpo[:80])
c, _ = codigo("/api/passo?z=abc")
assert c == 400, c
c, _ = codigo("/api/riccati?q=0.01&r=0")
assert c == 400, c
c, _ = codigo("/rota-que-nao-existe")
assert c == 404, c
c, _ = codigo("/api/resumo", metodo="POST")
assert c == 405, c
PY
kill $PID 2>/dev/null || true
trap - EXIT INT TERM

if [ "$falhas" -gt 0 ]; then
  echo "Testes de integração: $falhas falha(s)"
  exit 1
fi
echo "Testes de integração: todos passaram"
