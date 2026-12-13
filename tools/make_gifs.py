#!/usr/bin/env python3
"""Gera assets/demo.gif e assets/print.png (820x460) a partir da saída
REAL do ARA 369: roda `bin/ara369 demo` e `bin/ara369 json cv` e desenha
um terminal/painel de osciloscópio (fósforo verde sobre preto) com PIL.
Nenhum número é inventado aqui; o Python só desenha.
"""
import json
import os
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(RAIZ, "bin", "ara369")
LARG, ALT = 820, 460
FUNDO = (11, 15, 11)
TELA = (4, 20, 10)
VERDE = (138, 255, 128)
VERDE_MED = (57, 211, 83)
VERDE_FRACO = (93, 168, 100)
GRADE = (20, 64, 31)
AMBAR = (255, 176, 0)
PALIDO = (232, 255, 232)
CINZA = (157, 184, 157)
MOLDURA = (46, 59, 46)

FONTES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
]


def fonte(tamanho):
    for caminho in FONTES:
        if os.path.exists(caminho):
            return ImageFont.truetype(caminho, tamanho)
    return ImageFont.load_default()


def roda(args):
    proc = subprocess.run([BIN] + args, capture_output=True, text=True,
                          timeout=60, cwd=RAIZ)
    if proc.returncode != 0:
        sys.exit(f"falha ao rodar {args}: {proc.stderr}")
    return proc.stdout


def cabecalho(d, titulo):
    d.rectangle([0, 0, LARG, ALT], fill=FUNDO)
    d.rectangle([14, 14, LARG - 14, ALT - 14], outline=MOLDURA, width=3)
    d.text((30, 26), "ARA 369", font=fonte(26), fill=VERDE)
    d.text((30, 58), "O ESTADO, ESTIMADO", font=fonte(13), fill=AMBAR)
    d.text((LARG - 30, 30), titulo, font=fonte(13), fill=CINZA, anchor="ra")
    d.line([30, 84, LARG - 30, 84], fill=MOLDURA, width=1)


def quadro_terminal(linhas, visiveis):
    img = Image.new("RGB", (LARG, ALT), FUNDO)
    d = ImageDraw.Draw(img)
    cabecalho(d, "$ ./bin/ara369 demo")
    d.rectangle([30, 96, LARG - 30, ALT - 30], fill=TELA, outline=(28, 38, 28), width=4)
    f = fonte(14)
    altura_linha = 17
    max_linhas = (ALT - 30 - 108) // altura_linha
    trecho = linhas[:visiveis][-max_linhas:]
    y = 106
    for linha in trecho:
        cor = VERDE
        if linha.startswith("["):
            cor = AMBAR
        elif linha.startswith("=") or linha.startswith(" ARA") or linha.startswith(" O estado"):
            cor = VERDE_FRACO
        d.text((44, y), linha[:88], font=f, fill=cor)
        y += altura_linha
    if visiveis < len(linhas):
        d.rectangle([44, y + 2, 52, y + 15], fill=VERDE_MED)
    return img
  

def quadro_print(linhas_demo, cv):
    img = Image.new("RGB", (LARG, ALT), FUNDO)
    d = ImageDraw.Draw(img)
    cabecalho(d, "painel · 127.0.0.1:3690")
    # tela do osciloscópio com os traços reais do cenário CV
    x0, y0, x1, y1 = 30, 96, 520, 376
    d.rectangle([x0, y0, x1, y1], fill=TELA, outline=(28, 38, 28), width=4)
    gx0, gy0, gx1, gy1 = x0 + 34, y0 + 16, x1 - 16, y1 - 30
    for i in range(11):
        x = gx0 + i * (gx1 - gx0) / 10
        d.line([x, gy0, x, gy1], fill=GRADE)
        y = gy0 + i * (gy1 - gy0) / 10
        d.line([gx0, y, gx1, y], fill=GRADE)
    d.rectangle([gx0, gy0, gx1, gy1], outline=(46, 125, 59), width=2)

    def px(t):
        return gx0 + t * (gx1 - gx0) / 30.0

    def py(p):
        return gy1 - p * (gy1 - gy0) / 48.0

    for t, z in zip(cv["t"], cv["medidas"]):
        d.ellipse([px(t) - 2, py(z) - 2, px(t) + 2, py(z) + 2],
                  fill=(120, 160, 125))
    for serie, cor, larg in [(cv["verdade"], AMBAR, 2),
                             (cv["filtrado"], VERDE_MED, 3),
                             (cv["suavizado"], PALIDO, 2)]:
        pontos = [(px(t), py(p)) for t, p in zip(cv["t"], serie)]
        d.line(pontos, fill=cor, width=larg)
    f12 = fonte(12)
    d.text((gx0, y1 - 22), "verdade", font=f12, fill=AMBAR)
    d.text((gx0 + 80, y1 - 22), "filtrado", font=f12, fill=VERDE_MED)
    d.text((gx0 + 170, y1 - 22), "suavizado RTS", font=f12, fill=PALIDO)
    d.text((gx0 + 300, y1 - 22), "medidas", font=f12, fill=CINZA)
    # leituras reais à direita
    leituras = [
        ("RMSE medidas", f"{cv['rmse_medidas']:.6f}"),
        ("RMSE filtrado", f"{cv['rmse_filtrado']:.6f}"),
        ("RMSE suavizado", f"{cv['rmse_suavizado']:.6f}"),
        ("NIS médio", f"{cv['nis_medio']:.6f}"),
        ("velocidade est.", f"{cv['velocidade_final']:.6f}"),
        ("velocidade real", "1.500000"),
        ("K (regime)", f"{cv['K'][0]:.6f}, {cv['K'][1]:.6f}"),
    ]
    x = 544
    d.text((x, 100), "LEITURAS CV", font=fonte(13), fill=VERDE)
    y = 128
    for rotulo, valor in leituras:
        d.text((x, y), rotulo, font=f12, fill=CINZA)
        d.text((x, y + 16), valor, font=fonte(16), fill=VERDE)
        y += 42
    d.text((30, ALT - 52), "Assembly x86-64 (NASM) · Joseph · RTS · LCG determinístico",
           font=f12, fill=VERDE_FRACO)
    d.text((30, ALT - 34), linhas_demo[1].strip(), font=f12, fill=CINZA)
    return img


def main():
    demo = roda(["demo"])
    linhas = demo.rstrip("\n").split("\n")
    cv = json.loads(roda(["json", "cv", "60", "369"]))

    quadros, duracoes = [], []
    passo = 2
    for visiveis in range(passo, len(linhas) + passo, passo):
        quadros.append(quadro_terminal(linhas, min(visiveis, len(linhas))))
        duracoes.append(560)
    quadros.append(quadro_print(linhas, cv))
    duracoes.append(2600)
    total = sum(duracoes) / 1000.0
    caminho_gif = os.path.join(RAIZ, "assets", "demo.gif")
    quadros[0].save(caminho_gif, save_all=True, append_images=quadros[1:],
                    duration=duracoes, loop=0, optimize=True)
    caminho_print = os.path.join(RAIZ, "assets", "print.png")
    quadro_print(linhas, cv).save(caminho_print)
    print(f"demo.gif: {len(quadros)} quadros, {total:.1f}s, "
          f"{os.path.getsize(caminho_gif)} bytes")
    print(f"print.png: {os.path.getsize(caminho_print)} bytes")


if __name__ == "__main__":
    main()
