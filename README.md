# ARA 369 — Teoria da estimação / filtro de Kalman em Assembly

![logo](assets/logo.svg)

**O estado, estimado**

![demo](assets/demo.gif)

![print](assets/print.png)

![grafico](assets/grafico.svg)

Agente matemático da família ARA, de **allyxzs**: um filtro de Kalman
completo escrito em **Assembly x86-64 (NASM)**, com doubles SSE2 e a libc
apenas para entrada/saída (`printf`, `puts`, `strcmp`, `strtod`, `strtol`).
Toda a matemática — predição, ganho, covariância na forma de Joseph,
inovação, NIS, Riccati estacionária, suavizador RTS e até as medidas
pseudoaleatórias (LCG + Irwin-Hall) — vive em `src/ara369.asm`.
Identidade visual: painel de instrumento de voo / osciloscópio antigo,
fósforo verde sobre preto, grade fina.

## O que ele calcula

- **Kalman 1D** (constante/passeio aleatório): predição `P- = P + q`,
  inovação `y = z - x-`, `S = P- + r`, ganho `K = P-/S`, atualização
  `x = x- + K·y` e covariância na **forma de Joseph**
  `P = (1-K)²·P- + K²·r`, numericamente estável e sempre não-negativa.
- **Kalman 2D velocidade constante**: estado `[posição; velocidade]`,
  `F = [[1, dt], [0, 1]]`, `H = [1, 0]`,
  `Q = q·[[dt⁴/4, dt³/2], [dt³/2, dt²]]` (aceleração branca contínua) e
  Joseph matricial `P = (I-KH)·P-·(I-KH)ᵀ + K·r·Kᵀ`.
- **Inovação e NIS** (`y²/S`): NIS médio perto de 1 indica modelo
  calibrado; inovação média perto de 0 indica ausência de viés.
- **Riccati estacionária 1D** em forma fechada:
  `P- = (q + √(q² + 4qr))/2`, conferida contra 2000 iterações do filtro.
  Com `q = r = 1`, `P-` é a **razão áurea** `1.6180339887` e
  `K = P = 0.6180339887`.
- **Suavizador RTS** (Rauch–Tung–Striebel): passada para trás que usa as
  medidas futuras e reduz o RMSE do rastreio quase pela metade.
- **Medidas determinísticas**: LCG `s ← (1103515245·s + 12345) mod 2³¹`
  e gaussiana aproximada por Irwin-Hall (soma de 12 uniformes − 6),
  tudo no próprio Assembly — demo e testes reproduzíveis byte a byte.

## Resultados reais (conferidos)

| Cenário | Resultado |
|---|---|
| Passo 1D `x=0, P=1, q=0, z=2, r=1` | `K=0.500000`, `x=1.000000`, `P=0.500000`, `NIS=2.000000` |
| 10 medidas em torno de 1 (`q=0.01, r=0.25`) | `x=1.022940`, `P=0.046954`, `K` final `0.187817` |
| Riccati `q=0.01, r=1` | `P-=0.1051249220`, `K=P=0.0951249220` |
| Riccati `q=r=1` | `P-=1.6180339887` (razão áurea), `K=P=0.6180339887` |
| CV 2D, 60 passos, `dt=0.5`, velocidade real 1.5 | posição `45.164559` (real 45), velocidade `1.580708` |
| CV 2D: RMSE medidas / filtrado / suavizado | `0.539432` / `0.277874` / `0.145036` |
| CV 2D: NIS médio / inovação média | `1.084486` / `+0.074084` |
| CV 2D: ganho em regime | `K=(0.376107, 0.176620)` |
| Constante 3.0, 200 medidas (seed 42) | `x=3.074633`, RMSE `0.519445` → `0.081380`, NIS `1.066753` |

## Como rodar

Requer NASM e gcc/cc (Ubuntu: `sudo apt-get install -y nasm gcc`).
O lançador `bin/ara369` acha o NASM em `$NASM`, `~/nasm-ara369/bin/nasm`
ou no `PATH`, monta `src/ara369.asm` e linka para `build/ara369` na
primeira execução.

```sh
./bin/ara369 demo          # demonstração determinística
./bin/ara369 test          # 76 testes internos do núcleo
make test                  # testes internos + integração (inclui web)
make demo
make grafico               # regenera assets/grafico.svg (byte a byte)
make serve                 # painel em http://127.0.0.1:3690/
```

## Comandos

```text
ARA 369 — Teoria da estimação / filtro de Kalman em Assembly x86-64
O estado, estimado
Uso: ./bin/ara369 <comando> [argumentos]
  demo                     demonstração determinística completa
  passo <x> <P> <q> <z> <r>  um passo predição+atualização 1D
  sequencia [q] [r]        10 medidas fixas, x0=0, P0=1
  riccati <q> <r>          regime estacionário 1D (forma fechada)
  simula [n] [seed]        constante 3,0 com ruído (LCG determinístico)
  cv [n] [seed]            rastreio velocidade constante + RTS
  suaviza [n] [seed]       detalhe do suavizador RTS do cenário CV
  grafico                  SVG do rastreio CV (stdout)
  test                     testes internos do núcleo
  serve [--port 3690]      painel web em 127.0.0.1 (despachante Python)
  --version                versão
```

### `passo` — um passo predição + atualização

```sh
./bin/ara369 passo 0 1 0 2 1
```

```text
passo 1D: x=0.000000 P=1.000000 q=0.000000 z=2.000000 r=1.000000
  predição:  x-=0.000000  P-=1.000000
  inovação:  y=2.000000  S=2.000000  NIS=2.000000
  ganho:     K=0.500000
  atualizado: x=1.000000  P=0.500000 (Joseph)
```

### `riccati` — regime estacionário

```sh
./bin/ara369 riccati 0.01 1
```

```text
riccati 1D: q=0.010000 r=1.000000
  P- estacionário = 0.1051249220
  K estacionário  = 0.0951249220
  P estacionário  = 0.0951249220
  iteração (2000 passos desde P=10): P=0.0951249220 K=0.0951249220
```

### `cv` — rastreio velocidade constante (trecho)

```sh
./bin/ara369 cv
```

```text
cv 2D: velocidade constante verdadeira 1.5, dt=0.5, q=0.05, r=0.25, n=60, seed=369
  k   t      verdade   z         posição   velocidade  K0        K1        NIS
  1   0.5    0.7500    1.545480  1.288034  0.518110    0.833420  0.335242  1.591509
  2   1.0    1.5000    1.295413  1.378870  0.348240    0.668393  0.674954  0.084017
  3   1.5    2.2500    2.209189  1.979697  0.741409    0.650270  0.599162  0.602369
  ...
  final: posição=45.164559 (verdade 45.000000) velocidade=1.580708 (verdade 1.500000)
  P final: [[0.094027, 0.044155], [0.044155, 0.046987]]  K=(0.376107, 0.176620)
  RMSE medidas=0.539432  RMSE filtrado=0.277874  RMSE suavizado (RTS)=0.145036
  NIS médio=1.084486 (esperado ~1)  inovação média=+0.074084 (esperado ~0)
```

### `suaviza` — suavizador RTS

```sh
./bin/ara369 suaviza
```

```text
suavizador RTS sobre o cenário CV: n=60, seed=369
  k   verdade   filtrado  suavizado  v_filtrada  v_suavizada  P00_filt  P00_suav
  1   0.7500    1.288034  1.078754   0.518110    1.387380     0.208355  0.081014
  2   1.5000    1.378870  1.777276   0.348240    1.406710     0.167098  0.053893
  3   2.2500    1.979697  2.486267   0.741409    1.429254     0.162568  0.039822
  4   3.0000    3.183769  3.204961   1.370921    1.445523     0.150845  0.033504
  5   3.7500    3.946967  3.931002   1.420214    1.458639     0.137011  0.031183
  60  45.0000    45.164559  45.164559   1.580708    1.580708     0.094027  0.094027
  RMSE filtrado=0.277874  RMSE suavizado=0.145036  (último ponto: suavizado = filtrado)
```

### `simula` — constante com ruído

```sh
./bin/ara369 simula
```

```text
simula 1D: constante verdadeira 3.000000, n=200, seed=42, q=0.001, r=0.25
  estimativa final x=3.074633  P=0.015319  K=0.061277
  RMSE medidas=0.519445  RMSE filtrado=0.081380
  NIS médio=1.066753 (esperado ~1)  inovação média=+0.022762 (esperado ~0)
```

### `demo` — saída completa (36 linhas, determinística)

```text
==============================================================
 ARA 369 — Teoria da estimação / filtro de Kalman (Assembly)
 O estado, estimado
==============================================================
[1] Um passo 1D: x=0, P=1, q=0, z=2, r=1
  inovação:  y=2.000000  S=2.000000  NIS=2.000000
  ganho:     K=0.500000
  atualizado: x=1.000000  P=0.500000 (Joseph)
[2] Dez medidas em torno de 1 (q=0.01, r=0.25)
  k     z         K         x         P         y         NIS
  1   1.000000  0.801587  0.801587  0.200397  +1.000000  0.793651
  2   1.200000  0.456990  0.983658  0.114248  +0.398413  0.344774
  3   0.900000  0.331993  0.955884  0.082998  -0.083658  0.018701
  4   1.100000  0.271133  0.994959  0.067783  +0.144116  0.060552
  5   1.050000  0.237301  1.008020  0.059325  +0.055041  0.009243
  6   0.950000  0.217099  0.995424  0.054275  -0.058020  0.010542
  7   1.150000  0.204518  1.027038  0.051129  +0.154576  0.076028
  8   1.000000  0.196476  1.021725  0.049119  -0.027038  0.002350
  9   1.080000  0.191250  1.032870  0.047812  +0.058275  0.010986
  10  0.980000  0.187817  1.022940  0.046954  -0.052870  0.009081
  final: x=1.022940 P=0.046954
[3] Regime estacionário (Riccati): q=0.01, r=1
    P-=0.1051249220  K=0.0951249220  P=0.0951249220
    com q=r=1: P-=1.6180339887 (razão áurea), K=P=0.6180339887
[4] Rastreio CV 2D: 60 passos, dt=0.5, velocidade verdadeira 1.5
  final: posição=45.164559 (verdade 45.000000) velocidade=1.580708 (verdade 1.500000)
  P final: [[0.094027, 0.044155], [0.044155, 0.046987]]  K=(0.376107, 0.176620)
  RMSE medidas=0.539432  RMSE filtrado=0.277874  RMSE suavizado (RTS)=0.145036
  NIS médio=1.084486 (esperado ~1)  inovação média=+0.074084 (esperado ~0)
[5] Constante 3.0 estimada de 200 medidas ruidosas (seed 42)
  estimativa final x=3.074633  P=0.015319  K=0.061277
  RMSE medidas=0.519445  RMSE filtrado=0.081380
  NIS médio=1.066753 (esperado ~1)  inovação média=+0.022762 (esperado ~0)
Leitura: K pesa a medida contra a predição; P encolhe com
evidência e cresce com q; NIS médio perto de 1 indica modelo
calibrado; o RTS usa o futuro e corta o RMSE quase pela metade.
```

## Painel web e API

`./bin/ara369 serve` sobe o painel de osciloscópio em
**http://127.0.0.1:3690/** (só loopback). Assembly puro não tem sockets
portáveis sem reinventar a pilha de rede, então um despachante mínimo e
documentado em Python (`src/web.py`) escuta a porta e **só entrega
respostas do binário Assembly**: a página vem de `ara369 pagina` e cada
rota `/api/*` chama `ara369 json ...`. Nenhuma conta de Kalman é feita
em Python.

| Rota | Descrição |
|---|---|
| `GET /` | painel (HTML gerado pelo núcleo Assembly) |
| `GET /api/resumo` | Riccati + CV + simulação em JSON |
| `GET /api/passo?x=0&P=1&q=0&z=2&r=1` | um passo 1D (`z` obrigatório) |
| `GET /api/riccati?q=0.01&r=1` | regime estacionário |
| `GET /api/cv?n=60&seed=369` | rastreio CV com séries completas |
| `GET /api/simula?n=200&seed=42` | constante 3.0 com ruído |

Erros: parâmetros inválidos → `400`, rota desconhecida → `404`,
método diferente de GET → `405`, sempre com JSON `{"erro": "..."}`.

Exemplo real de `/api/resumo`:

```json
{"projeto": "ARA 369", "slogan": "O estado, estimado", "linguagem": "Assembly x86-64 (NASM)", "riccati_q001_r1": {"P_prior": 0.1051249220, "K": 0.0951249220, "P": 0.0951249220}, "cv": {"n": 60, "seed": 369, "rmse_medidas": 0.539432, "rmse_filtrado": 0.277874, "rmse_suavizado": 0.145036, "nis_medio": 1.084486, "velocidade_final": 1.580708}, "simula": {"n": 200, "seed": 42, "x": 3.074633, "rmse_medidas": 0.519445, "rmse_filtrado": 0.081380, "nis_medio": 1.066753}}
```

## Testes

- **76 testes internos** em Assembly (`./bin/ara369 test`): LCG e
  gaussiana (média/variância de 20000 amostras), passo 1D, Joseph,
  limites `r→∞`/`q→∞`, `K=P=1/(n+1)` sem ruído de processo, sequência
  fixa, Riccati (razão áurea, monotonicidade, iteração × forma fechada),
  CV de um passo calculado à mão, cenário CV completo (RMSE, NIS,
  simetria e determinante de `P`, ganho em regime), RTS e simulação 1D.
  Todas as âncoras foram conferidas em Python antes de entrar nos testes.
- **Integração** (`tests/testes.sh`): versão, demo determinística,
  `grafico.svg` byte a byte, âncoras de CLI, códigos de erro, JSON
  válido e web `200/400/404/405` em porta de teste.
- CI (`.github/workflows/ci.yml`, `ubuntu-24.04`): instala `nasm gcc`,
  roda `make test`, `--version`, `demo` e confere o gráfico com
  `git diff --exit-code`.

## Estrutura

```text
ara369/
├── assets/
│   ├── logo.svg        # osciloscópio com traços de Kalman
│   ├── grafico.svg     # gerado pelo núcleo (make grafico)
│   ├── demo.gif        # 820x460, ~13 s, da saída real da demo
│   └── print.png       # painel com traços e leituras reais
├── bin/ara369          # lançador (acha NASM, monta e linka)
├── src/
│   ├── ara369.asm      # núcleo completo em Assembly x86-64
│   └── web.py          # despachante HTTP documentado (sem matemática)
├── tests/testes.sh     # integração + web
├── tools/make_gifs.py  # gera demo.gif/print.png da saída real (PIL)
├── Makefile            # build/test/demo/grafico/serve/clean
├── CHANGELOG.md
└── LICENSE             # MIT, allyxzs
```

## Ressalvas honestas

- A gaussiana é Irwin-Hall (soma de 12 uniformes − 6): variância 1 e
  formato muito próximo do normal, mas suporte limitado a `[−6, 6]` e
  caudas um pouco mais leves. É uma escolha deliberada de
  determinismo/simplicidade em Assembly, não um gerador criptográfico.
- O LCG de 31 bits tem período `2³¹` e correlações conhecidas; serve
  para cenários reproduzíveis, não para Monte Carlo sério.
- O cenário CV tem parâmetros fixos (`dt=0.5`, `q=0.05`, `r=0.25`,
  velocidade real 1.5); `n` (2–512) e `seed` são ajustáveis. O passo 1D
  e a Riccati aceitam parâmetros livres.
- O núcleo é x86-64 (System V, SSE2); não roda em ARM sem portar.
- A web depende do despachante Python documentado; o Assembly gera a
  página e todos os números, mas quem escuta o socket é o Python.
- Números impressos com ponto decimal (convenção do `printf`), texto
  em pt-BR.

## Crédito

Projeto de **allyxzs**, família ARA de agentes matemáticos.
Licença MIT — veja `LICENSE`.
