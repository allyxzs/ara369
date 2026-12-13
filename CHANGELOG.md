# Changelog

## 1.0.0 — 2026-12-13

- Lançamento inicial do ARA 369: teoria da estimação / filtro de Kalman
  em Assembly x86-64 (NASM, doubles SSE2, libc só para E/S).
- Kalman 1D e 2D velocidade constante, covariância na forma de Joseph,
  inovação e NIS, Riccati estacionária em forma fechada, suavizador RTS.
- Medidas pseudoaleatórias determinísticas: LCG + Irwin-Hall no próprio
  Assembly (demo e testes reproduzíveis byte a byte).
- Comandos: demo, passo, sequencia, riccati, simula, cv, suaviza,
  grafico (SVG gerado pelo núcleo), test e serve (painel de
  osciloscópio em 127.0.0.1:3690 via despachante Python documentado).
- 76 testes internos do núcleo + testes de integração em shell.
