; ARA 369 — Teoria da estimação / filtro de Kalman
; Linguagem principal: Assembly.
; x86-64 (NASM), doubles SSE2, libc apenas para printf/puts/strcmp/strtod/strtol.
; Todo o núcleo matemático (Kalman 1D e 2D velocidade constante, ganho,
; covariância na forma de Joseph, inovação/NIS, Riccati estacionária,
; suavizador RTS e medidas pseudoaleatórias via LCG) vive neste arquivo.
; Slogan: "O estado, estimado". Porta web: 3690 (despachante Python
; documentado em src/web.py, pois Assembly puro não tem sockets portáveis
; sem reinventar a pilha; ele só entrega respostas deste binário).
;
; Convenções internas:
; - estado do filtro 1D nos globais k_*; do filtro CV nos globais cv_*;
; - passo1d/passo_cv não chamam funções e usam xmm0-xmm7;
; - histórico do cenário CV nos vetores h_* (máx. 512 passos) para o
;   suavizador RTS, o gráfico SVG e a API JSON.

default rel
bits 64

extern printf
extern puts
extern strcmp
extern strtod
extern strtol

global main

%define MAXN 512

section .rodata
align 16
absmask:    dq 0x7fffffffffffffff, 0
c_0:        dq 0.0
c_1:        dq 1.0
c_2:        dq 2.0
c_3:        dq 3.0
c_4:        dq 4.0
c_6:        dq 6.0
c_0p5:      dq 0.5
c_0p25:     dq 0.25
c_1p5:      dq 1.5
c_2p31:     dq 2147483648.0
c_dt:       dq 0.5
c_q_cv:     dq 0.05
c_r_cv:     dq 0.25
c_vtrue:    dq 1.5
c_q_1d:     dq 0.001
c_r_1d:     dq 0.25
c_truth1d:  dq 3.0
tol_1e9:    dq 1.0e-9
tol_1e6:    dq 1.0e-6
tol_1e4:    dq 1.0e-4
tol_1e3:    dq 1.0e-3
tol_1e2:    dq 1.0e-2

; medidas fixas do comando sequência
zs_fixas:   dq 1.0, 1.2, 0.9, 1.1, 1.05, 0.95, 1.15, 1.0, 1.08, 0.98
%define N_ZS 10

str_version: db "ARA 369 1.0.0", 0
str_ajuda1:  db "ARA 369 — Teoria da estimação / filtro de Kalman em Assembly x86-64", 0
str_ajuda2:  db "O estado, estimado", 0
str_ajuda3:  db "Uso: ./bin/ara369 <comando> [argumentos]", 0
str_ajuda4:  db "  demo                     demonstração determinística completa", 0
str_ajuda5:  db "  passo <x> <P> <q> <z> <r>  um passo predição+atualização 1D", 0
str_ajuda6:  db "  sequencia [q] [r]        10 medidas fixas, x0=0, P0=1", 0
str_ajuda7:  db "  riccati <q> <r>          regime estacionário 1D (forma fechada)", 0
str_ajuda8:  db "  simula [n] [seed]        constante 3,0 com ruído (LCG determinístico)", 0
str_ajuda9:  db "  cv [n] [seed]            rastreio velocidade constante + RTS", 0
str_ajuda10: db "  suaviza [n] [seed]       detalhe do suavizador RTS do cenário CV", 0
str_ajuda11: db "  grafico                  SVG do rastreio CV (stdout)", 0
str_ajuda12: db "  test                     testes internos do núcleo", 0
str_ajuda13: db "  serve [--port 3690]      painel web em 127.0.0.1 (despachante Python)", 0
str_ajuda14: db "  --version                versão", 0
str_erro_uso: db "Erro: comando desconhecido ou argumentos inválidos. Veja: ./bin/ara369 ajuda", 0
str_erro_param: db "Erro: parâmetros fora do domínio (P>=0, q>=0, r>0, n entre 2 e 512).", 0

nome_version1: db "--version", 0
nome_version2: db "version", 0
nome_ajuda1:   db "ajuda", 0
nome_ajuda2:   db "help", 0
nome_ajuda3:   db "--help", 0
nome_demo:     db "demo", 0
nome_test1:    db "test", 0
nome_test2:    db "testes", 0
nome_grafico:  db "grafico", 0
nome_passo:    db "passo", 0
nome_sequencia: db "sequencia", 0
nome_riccati:  db "riccati", 0
nome_simula:   db "simula", 0
nome_cv:       db "cv", 0
nome_suaviza:  db "suaviza", 0
nome_json:     db "json", 0
nome_pagina:   db "pagina", 0
sub_resumo:   db "resumo", 0
sub_passo:    db "passo", 0
sub_riccati:  db "riccati", 0
sub_cv:       db "cv", 0
sub_simula:   db "simula", 0

fmt_s_nl:     db "%s", 10, 0
fmt_ok:       db "ok - %s", 10, 0
fmt_falha:    db "FALHA - %s (obtido %.10f, esperado %.10f)", 10, 0
fmt_falha_b:  db "FALHA - %s", 10, 0
fmt_testes:   db "Testes: %ld/%ld passaram", 10, 0

section .bss
g_argc:     resq 1
g_argv:     resq 1
rng_state:  resq 1
; filtro 1D
k_x:        resq 1
k_P:        resq 1
k_q:        resq 1
k_r:        resq 1
k_z:        resq 1
k_Pprior:   resq 1
k_y:        resq 1
k_S:        resq 1
k_K:        resq 1
k_nis:      resq 1
; filtro CV 2D
cv_p:       resq 1
cv_v:       resq 1
cv_P00:     resq 1
cv_P01:     resq 1
cv_P10:     resq 1
cv_P11:     resq 1
cv_dt:      resq 1
cv_q:       resq 1
cv_r:       resq 1
cv_z:       resq 1
cv_pp:      resq 1
cv_pv:       resq 1
cv_Pp00:    resq 1
cv_Pp01:    resq 1
cv_Pp10:    resq 1
cv_Pp11:    resq 1
cv_y:       resq 1
cv_S:       resq 1
cv_K0:      resq 1
cv_K1:      resq 1
cv_nis:     resq 1
; riccati
r_q:        resq 1
r_r:        resq 1
r_Pprior:   resq 1
r_K:        resq 1
r_Ppost:    resq 1
; cenário / estatísticas
sim_n:      resq 1
sim_seed:   resq 1
st_rmse_bruto: resq 1
st_rmse_filt:  resq 1
st_rmse_suav:  resq 1
st_nis_medio:  resq 1
st_inov_media: resq 1
st1_rmse_bruto: resq 1
st1_rmse_filt:  resq 1
st1_nis_medio:  resq 1
st1_inov_media: resq 1
tmp_a:      resq 1
tmp_b:      resq 1
tmp_c:      resq 1
tmp_d:      resq 1
tmp_e:      resq 1
tmp_f:      resq 1
tmp_g:      resq 1
tmp_h:      resq 1
test_total: resq 1
test_fails: resq 1
; histórico CV (para RTS, gráfico e JSON)
h_t:        resq MAXN
h_verd:     resq MAXN
h_z:        resq MAXN
h_p:        resq MAXN
h_v:        resq MAXN
h_pp:       resq MAXN
h_pv:       resq MAXN
h_P00:      resq MAXN
h_P01:      resq MAXN
h_P10:      resq MAXN
h_P11:      resq MAXN
h_Pp00:     resq MAXN
h_Pp01:     resq MAXN
h_Pp10:     resq MAXN
h_Pp11:     resq MAXN
h_ps:       resq MAXN
h_vs:       resq MAXN
h_Ps00:     resq MAXN
h_Ps01:     resq MAXN
h_Ps10:     resq MAXN
h_Ps11:     resq MAXN

section .text

; ---------------------------------------------------------------- LCG
; s <- (1103515245*s + 12345) mod 2^31 ; u = s / 2^31 em [0,1)
rng_seed:
    mov rax, rdi
    and rax, 0x7fffffff
    mov [rng_state], rax
    ret

rng_uniform:
    mov rax, [rng_state]
    imul rax, rax, 1103515245
    add rax, 12345
    and rax, 0x7fffffff
    mov [rng_state], rax
    cvtsi2sd xmm0, rax
    divsd xmm0, [c_2p31]
    ret

; gaussiana aproximada: soma de 12 uniformes - 6 (Irwin-Hall, var 1)
rng_gauss:
    sub rsp, 8
    xorps xmm1, xmm1
    mov ecx, 12
.loop:
    call rng_uniform
    addsd xmm1, xmm0
    dec ecx
    jnz .loop
    movsd xmm0, xmm1
    subsd xmm0, [c_6]
    add rsp, 8
    ret

; ---------------------------------------------------------------- Kalman 1D
; predição: x- = x ; P- = P + q
; inovação: y = z - x- ; S = P- + r ; K = P-/S
; atualização: x = x- + K*y ; P = (1-K)^2 P- + K^2 r   (Joseph)
; NIS = y^2/S (esperado ~1 se o modelo estiver calibrado)
passo1d:
    movsd xmm0, [k_P]
    addsd xmm0, [k_q]          ; P-
    movsd [k_Pprior], xmm0
    movsd xmm1, [k_z]
    subsd xmm1, [k_x]          ; y
    movsd [k_y], xmm1
    movsd xmm2, xmm0
    addsd xmm2, [k_r]          ; S
    movsd [k_S], xmm2
    movsd xmm3, xmm0
    divsd xmm3, xmm2           ; K
    movsd [k_K], xmm3
    movsd xmm4, [k_x]
    movsd xmm5, xmm3
    mulsd xmm5, xmm1
    addsd xmm4, xmm5
    movsd [k_x], xmm4
    movsd xmm5, [c_1]
    subsd xmm5, xmm3           ; 1-K
    movsd xmm6, xmm5
    mulsd xmm6, xmm5
    mulsd xmm6, xmm0           ; (1-K)^2 P-
    movsd xmm7, xmm3
    mulsd xmm7, xmm3
    mulsd xmm7, [k_r]          ; K^2 r
    addsd xmm6, xmm7
    movsd [k_P], xmm6
    movsd xmm5, xmm1
    mulsd xmm5, xmm1
    divsd xmm5, xmm2           ; NIS
    movsd [k_nis], xmm5
    ret

; ---------------------------------------------------------------- Kalman CV 2D
; estado [posição; velocidade], F = [[1,dt],[0,1]], H = [1,0]
; Q = q * [[dt^4/4, dt^3/2],[dt^3/2, dt^2]] (aceleração branca contínua)
; P na forma de Joseph: P = (I-KH) P- (I-KH)^T + K r K^T
passo_cv:
    ; predição do estado
    movsd xmm0, [cv_dt]
    mulsd xmm0, [cv_v]
    addsd xmm0, [cv_p]
    movsd [cv_pp], xmm0
    movsd xmm0, [cv_v]
    movsd [cv_pv], xmm0
    ; potências de dt
    movsd xmm0, [cv_dt]
    movsd xmm1, xmm0
    mulsd xmm1, xmm0           ; dt^2
    movsd [tmp_a], xmm1
    movsd xmm2, xmm1
    mulsd xmm2, xmm0           ; dt^3
    movsd [tmp_b], xmm2
    movsd xmm3, xmm2
    mulsd xmm3, xmm0           ; dt^4
    movsd [tmp_c], xmm3
    ; Pp00 = P00 + dt*P10 + dt*(P01 + dt*P11) + q*dt^4/4
    movsd xmm0, [cv_P01]
    movsd xmm1, [cv_dt]
    mulsd xmm1, [cv_P11]
    addsd xmm0, xmm1
    mulsd xmm0, [cv_dt]
    addsd xmm0, [cv_P00]
    movsd xmm1, [cv_dt]
    mulsd xmm1, [cv_P10]
    addsd xmm0, xmm1
    movsd xmm1, [cv_q]
    mulsd xmm1, [tmp_c]
    divsd xmm1, [c_4]
    addsd xmm0, xmm1
    movsd [cv_Pp00], xmm0
    ; Pp01 = P01 + dt*P11 + q*dt^3/2 ; Pp10 idem com P10
    movsd xmm1, [cv_q]
    mulsd xmm1, [tmp_b]
    divsd xmm1, [c_2]
    movsd [tmp_d], xmm1        ; q*dt^3/2
    movsd xmm0, [cv_P01]
    movsd xmm2, [cv_dt]
    mulsd xmm2, [cv_P11]
    addsd xmm0, xmm2
    addsd xmm0, xmm1
    movsd [cv_Pp01], xmm0
    movsd xmm0, [cv_P10]
    addsd xmm0, xmm2
    addsd xmm0, xmm1
    movsd [cv_Pp10], xmm0
    ; Pp11 = P11 + q*dt^2
    movsd xmm0, [cv_q]
    mulsd xmm0, [tmp_a]
    addsd xmm0, [cv_P11]
    movsd [cv_Pp11], xmm0
    ; inovação e ganho
    movsd xmm0, [cv_z]
    subsd xmm0, [cv_pp]
    movsd [cv_y], xmm0
    movsd xmm1, [cv_Pp00]
    addsd xmm1, [cv_r]
    movsd [cv_S], xmm1
    movsd xmm2, [cv_Pp00]
    divsd xmm2, xmm1
    movsd [cv_K0], xmm2
    movsd xmm3, [cv_Pp10]
    divsd xmm3, xmm1
    movsd [cv_K1], xmm3
    movsd xmm4, xmm0
    mulsd xmm4, xmm4
    divsd xmm4, xmm1
    movsd [cv_nis], xmm4
    ; atualização do estado
    movsd xmm4, xmm2
    mulsd xmm4, xmm0
    addsd xmm4, [cv_pp]
    movsd [cv_p], xmm4
    movsd xmm4, xmm3
    mulsd xmm4, xmm0
    addsd xmm4, [cv_pv]
    movsd [cv_v], xmm4
    ; Joseph: A = I-KH = [[1-K0,0],[-K1,1]]
    movsd xmm0, [c_1]
    subsd xmm0, xmm2           ; a = 1-K0
    movsd [tmp_a], xmm0
    ; AP = A Pp
    movsd xmm1, xmm0
    mulsd xmm1, [cv_Pp00]
    movsd [tmp_b], xmm1        ; AP00
    movsd xmm1, xmm0
    mulsd xmm1, [cv_Pp01]
    movsd [tmp_c], xmm1        ; AP01
    movsd xmm1, xmm3
    mulsd xmm1, [cv_Pp00]
    movsd xmm4, [cv_Pp10]
    subsd xmm4, xmm1
    movsd [tmp_d], xmm4        ; AP10 = Pp10 - K1*Pp00
    movsd xmm1, xmm3
    mulsd xmm1, [cv_Pp01]
    movsd xmm4, [cv_Pp11]
    subsd xmm4, xmm1
    movsd [tmp_e], xmm4        ; AP11 = Pp11 - K1*Pp01
    ; P00 = AP00*a + K0*r*K0
    movsd xmm0, [tmp_b]
    mulsd xmm0, [tmp_a]
    movsd xmm1, [cv_K0]
    mulsd xmm1, [cv_r]
    mulsd xmm1, [cv_K0]
    addsd xmm0, xmm1
    movsd [cv_P00], xmm0
    ; P01 = -AP00*K1 + AP01 + K0*r*K1
    movsd xmm0, [tmp_b]
    mulsd xmm0, [cv_K1]
    movsd xmm1, [tmp_c]
    subsd xmm1, xmm0
    movsd xmm0, [cv_K0]
    mulsd xmm0, [cv_r]
    mulsd xmm0, [cv_K1]
    addsd xmm1, xmm0
    movsd [cv_P01], xmm1
    ; P10 = AP10*a + K1*r*K0
    movsd xmm0, [tmp_d]
    mulsd xmm0, [tmp_a]
    movsd xmm1, [cv_K1]
    mulsd xmm1, [cv_r]
    mulsd xmm1, [cv_K0]
    addsd xmm0, xmm1
    movsd [cv_P10], xmm0
    ; P11 = -AP10*K1 + AP11 + K1*r*K1
    movsd xmm0, [tmp_d]
    mulsd xmm0, [cv_K1]
    movsd xmm1, [tmp_e]
    subsd xmm1, xmm0
    movsd xmm0, [cv_K1]
    mulsd xmm0, [cv_r]
    mulsd xmm0, [cv_K1]
    addsd xmm1, xmm0
    movsd [cv_P11], xmm1
    ret

; ---------------------------------------------------------------- Riccati 1D
; regime estacionário: P- = (q + sqrt(q^2 + 4 q r))/2 ; K = P-/(P-+r)
riccati_calc:
    movsd xmm0, [r_q]
    mulsd xmm0, xmm0
    movsd xmm1, [c_4]
    mulsd xmm1, [r_q]
    mulsd xmm1, [r_r]
    addsd xmm0, xmm1
    sqrtsd xmm0, xmm0
    addsd xmm0, [r_q]
    divsd xmm0, [c_2]
    movsd [r_Pprior], xmm0
    movsd xmm1, xmm0
    addsd xmm1, [r_r]
    divsd xmm0, xmm1
    movsd [r_K], xmm0
    movsd xmm1, [c_1]
    subsd xmm1, xmm0
    mulsd xmm1, [r_Pprior]
    movsd [r_Ppost], xmm1
    ret

; ---------------------------------------------------------------- cenário CV
; verdade: posição = 1,5*t, dt=0,5, q=0,05, r=0,25 (sigma=0,5)
; preenche h_*, estatísticas st_* e o suavizador RTS (h_ps/h_vs/h_Ps*)
run_cv:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    sub rsp, 72
    mov r12, [sim_n]
    mov rdi, [sim_seed]
    call rng_seed
    xorps xmm0, xmm0
    movsd [cv_p], xmm0
    movsd [cv_v], xmm0
    movsd [cv_P01], xmm0
    movsd [cv_P10], xmm0
    movsd [st_rmse_bruto], xmm0
    movsd [st_rmse_filt], xmm0
    movsd [st_nis_medio], xmm0
    movsd [st_inov_media], xmm0
    movsd xmm0, [c_1]
    movsd [cv_P00], xmm0
    movsd [cv_P11], xmm0
    movsd xmm0, [c_dt]
    movsd [cv_dt], xmm0
    movsd xmm0, [c_q_cv]
    movsd [cv_q], xmm0
    movsd xmm0, [c_r_cv]
    movsd [cv_r], xmm0
    xor ebx, ebx               ; i = 0
.loop:
    cmp rbx, r12
    jae .fim_loop
    lea rax, [rbx+1]
    cvtsi2sd xmm0, rax
    mulsd xmm0, [c_dt]         ; t
    movsd [tmp_f], xmm0
    mulsd xmm0, [c_vtrue]      ; verdade
    movsd [tmp_g], xmm0
    call rng_gauss
    mulsd xmm0, [c_0p5]
    addsd xmm0, [tmp_g]
    movsd [cv_z], xmm0
    movsd [tmp_h], xmm0
    call passo_cv
    ; grava histórico
    lea rax, [h_t]
    movsd xmm0, [tmp_f]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_verd]
    movsd xmm0, [tmp_g]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_z]
    movsd xmm0, [tmp_h]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_p]
    movsd xmm0, [cv_p]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_v]
    movsd xmm0, [cv_v]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_pp]
    movsd xmm0, [cv_pp]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_pv]
    movsd xmm0, [cv_pv]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P00]
    movsd xmm0, [cv_P00]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P01]
    movsd xmm0, [cv_P01]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P10]
    movsd xmm0, [cv_P10]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P11]
    movsd xmm0, [cv_P11]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_Pp00]
    movsd xmm0, [cv_Pp00]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_Pp01]
    movsd xmm0, [cv_Pp01]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_Pp10]
    movsd xmm0, [cv_Pp10]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_Pp11]
    movsd xmm0, [cv_Pp11]
    movsd [rax+rbx*8], xmm0
    ; estatísticas (somatórios por enquanto)
    movsd xmm0, [tmp_h]
    subsd xmm0, [tmp_g]
    mulsd xmm0, xmm0
    addsd xmm0, [st_rmse_bruto]
    movsd [st_rmse_bruto], xmm0
    movsd xmm0, [cv_p]
    subsd xmm0, [tmp_g]
    mulsd xmm0, xmm0
    addsd xmm0, [st_rmse_filt]
    movsd [st_rmse_filt], xmm0
    movsd xmm0, [st_nis_medio]
    addsd xmm0, [cv_nis]
    movsd [st_nis_medio], xmm0
    movsd xmm0, [st_inov_media]
    addsd xmm0, [cv_y]
    movsd [st_inov_media], xmm0
    inc rbx
    jmp .loop
.fim_loop:
    cvtsi2sd xmm7, r12         ; n
    movsd xmm0, [st_rmse_bruto]
    divsd xmm0, xmm7
    sqrtsd xmm0, xmm0
    movsd [st_rmse_bruto], xmm0
    movsd xmm0, [st_rmse_filt]
    divsd xmm0, xmm7
    sqrtsd xmm0, xmm0
    movsd [st_rmse_filt], xmm0
    movsd xmm0, [st_nis_medio]
    divsd xmm0, xmm7
    movsd [st_nis_medio], xmm0
    movsd xmm0, [st_inov_media]
    divsd xmm0, xmm7
    movsd [st_inov_media], xmm0
    ; ---- suavizador RTS: último ponto = filtrado
    lea rbx, [r12-1]           ; i = n-1
    lea rax, [h_p]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_ps]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_v]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_vs]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P00]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps00]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P01]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps01]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P10]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps10]
    movsd [rax+rbx*8], xmm0
    lea rax, [h_P11]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps11]
    movsd [rax+rbx*8], xmm0
    dec rbx                    ; i = n-2
.rts_loop:
    cmp rbx, 0
    jl .rts_fim
    lea r13, [rbx+1]           ; i+1
    ; det = Pp00*Pp11 - Pp01*Pp10  (Pp do passo i+1)
    lea rax, [h_Pp00]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_Pp11]
    mulsd xmm0, [rax+r13*8]
    lea rax, [h_Pp01]
    movsd xmm1, [rax+r13*8]
    lea rax, [h_Pp10]
    mulsd xmm1, [rax+r13*8]
    subsd xmm0, xmm1
    movsd [tmp_a], xmm0        ; det
    ; PfFT = [[Pf00+Pf01*dt, Pf01],[Pf10+Pf11*dt, Pf11]]
    lea rax, [h_P01]
    movsd xmm0, [rax+rbx*8]
    mulsd xmm0, [c_dt]
    lea rax, [h_P00]
    addsd xmm0, [rax+rbx*8]
    movsd [tmp_b], xmm0        ; PfFT00
    lea rax, [h_P11]
    movsd xmm0, [rax+rbx*8]
    mulsd xmm0, [c_dt]
    lea rax, [h_P10]
    addsd xmm0, [rax+rbx*8]
    movsd [tmp_c], xmm0        ; PfFT10
    ; G = PfFT * inv(Pp), inv = [[Pp11,-Pp01],[-Pp10,Pp00]]/det
    ; G00 = (PfFT00*Pp11 - Pf01*Pp10)/det
    lea rax, [h_Pp11]
    movsd xmm0, [tmp_b]
    mulsd xmm0, [rax+r13*8]
    lea rax, [h_P01]
    movsd xmm1, [rax+rbx*8]
    lea rax, [h_Pp10]
    mulsd xmm1, [rax+r13*8]
    subsd xmm0, xmm1
    divsd xmm0, [tmp_a]
    movsd [rbp-32], xmm0       ; G00
    ; G01 = (-PfFT00*Pp01 + Pf01*Pp00)/det
    lea rax, [h_P01]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Pp00]
    mulsd xmm0, [rax+r13*8]
    lea rax, [h_Pp01]
    movsd xmm1, [tmp_b]
    mulsd xmm1, [rax+r13*8]
    subsd xmm0, xmm1
    divsd xmm0, [tmp_a]
    movsd [rbp-40], xmm0       ; G01
    ; G10 = (PfFT10*Pp11 - Pf11*Pp10)/det
    lea rax, [h_Pp11]
    movsd xmm0, [tmp_c]
    mulsd xmm0, [rax+r13*8]
    lea rax, [h_P11]
    movsd xmm1, [rax+rbx*8]
    lea rax, [h_Pp10]
    mulsd xmm1, [rax+r13*8]
    subsd xmm0, xmm1
    divsd xmm0, [tmp_a]
    movsd [rbp-48], xmm0       ; G10
    ; G11 = (-PfFT10*Pp01 + Pf11*Pp00)/det
    lea rax, [h_P11]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_Pp00]
    mulsd xmm0, [rax+r13*8]
    lea rax, [h_Pp01]
    movsd xmm1, [tmp_c]
    mulsd xmm1, [rax+r13*8]
    subsd xmm0, xmm1
    divsd xmm0, [tmp_a]
    movsd [rbp-56], xmm0       ; G11
    ; dx = x_s[i+1] - x_pred[i+1]
    lea rax, [h_ps]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_pp]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_d], xmm0        ; dx0
    lea rax, [h_vs]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_pv]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_e], xmm0        ; dx1
    ; x_s[i] = x_f[i] + G dx
    movsd xmm0, [rbp-32]
    mulsd xmm0, [tmp_d]
    movsd xmm1, [rbp-40]
    mulsd xmm1, [tmp_e]
    addsd xmm0, xmm1
    lea rax, [h_p]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_ps]
    movsd [rax+rbx*8], xmm0
    movsd xmm0, [rbp-48]
    mulsd xmm0, [tmp_d]
    movsd xmm1, [rbp-56]
    mulsd xmm1, [tmp_e]
    addsd xmm0, xmm1
    lea rax, [h_v]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_vs]
    movsd [rax+rbx*8], xmm0
    ; D = Ps[i+1] - Pp[i+1]
    lea rax, [h_Ps00]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_Pp00]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_a], xmm0        ; D00
    lea rax, [h_Ps01]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_Pp01]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_b], xmm0        ; D01
    lea rax, [h_Ps10]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_Pp10]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_c], xmm0        ; D10
    lea rax, [h_Ps11]
    movsd xmm0, [rax+r13*8]
    lea rax, [h_Pp11]
    subsd xmm0, [rax+r13*8]
    movsd [tmp_d], xmm0        ; D11
    ; GD = G D
    movsd xmm0, [rbp-32]
    mulsd xmm0, [tmp_a]
    movsd xmm1, [rbp-40]
    mulsd xmm1, [tmp_c]
    addsd xmm0, xmm1
    movsd [rbp-64], xmm0       ; GD00
    movsd xmm0, [rbp-32]
    mulsd xmm0, [tmp_b]
    movsd xmm1, [rbp-40]
    mulsd xmm1, [tmp_d]
    addsd xmm0, xmm1
    movsd [rbp-72], xmm0       ; GD01
    movsd xmm0, [rbp-48]
    mulsd xmm0, [tmp_a]
    movsd xmm1, [rbp-56]
    mulsd xmm1, [tmp_c]
    addsd xmm0, xmm1
    movsd [rbp-80], xmm0       ; GD10
    movsd xmm0, [rbp-48]
    mulsd xmm0, [tmp_b]
    movsd xmm1, [rbp-56]
    mulsd xmm1, [tmp_d]
    addsd xmm0, xmm1
    movsd [rbp-88], xmm0       ; GD11
    ; Ps[i] = Pf[i] + GD G^T
    movsd xmm0, [rbp-64]
    mulsd xmm0, [rbp-32]
    movsd xmm1, [rbp-72]
    mulsd xmm1, [rbp-40]
    addsd xmm0, xmm1
    lea rax, [h_P00]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps00]
    movsd [rax+rbx*8], xmm0
    movsd xmm0, [rbp-64]
    mulsd xmm0, [rbp-48]
    movsd xmm1, [rbp-72]
    mulsd xmm1, [rbp-56]
    addsd xmm0, xmm1
    lea rax, [h_P01]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps01]
    movsd [rax+rbx*8], xmm0
    movsd xmm0, [rbp-80]
    mulsd xmm0, [rbp-32]
    movsd xmm1, [rbp-88]
    mulsd xmm1, [rbp-40]
    addsd xmm0, xmm1
    lea rax, [h_P10]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps10]
    movsd [rax+rbx*8], xmm0
    movsd xmm0, [rbp-80]
    mulsd xmm0, [rbp-48]
    movsd xmm1, [rbp-88]
    mulsd xmm1, [rbp-56]
    addsd xmm0, xmm1
    lea rax, [h_P11]
    addsd xmm0, [rax+rbx*8]
    lea rax, [h_Ps11]
    movsd [rax+rbx*8], xmm0
    dec rbx
    jmp .rts_loop
.rts_fim:
    xorps xmm0, xmm0
    movsd [st_rmse_suav], xmm0
    xor ebx, ebx
.suav_loop:
    cmp rbx, r12
    jae .suav_fim
    lea rax, [h_ps]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_verd]
    subsd xmm0, [rax+rbx*8]
    mulsd xmm0, xmm0
    addsd xmm0, [st_rmse_suav]
    movsd [st_rmse_suav], xmm0
    inc rbx
    jmp .suav_loop
.suav_fim:
    cvtsi2sd xmm7, r12
    movsd xmm0, [st_rmse_suav]
    divsd xmm0, xmm7
    sqrtsd xmm0, xmm0
    movsd [st_rmse_suav], xmm0
    add rsp, 72
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; ---------------------------------------------------------------- simulação 1D
; constante verdadeira 3,0; x0=0, P0=4, q=0,001, r=0,25 (sigma=0,5)
run_simula1d:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    sub rsp, 16
    mov r12, [sim_n]
    mov rdi, [sim_seed]
    call rng_seed
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [st1_rmse_bruto], xmm0
    movsd [st1_rmse_filt], xmm0
    movsd [st1_nis_medio], xmm0
    movsd [st1_inov_media], xmm0
    movsd xmm0, [c_4]
    movsd [k_P], xmm0
    movsd xmm0, [c_q_1d]
    movsd [k_q], xmm0
    movsd xmm0, [c_r_1d]
    movsd [k_r], xmm0
    xor ebx, ebx
.loop:
    cmp rbx, r12
    jae .fim
    call rng_gauss
    mulsd xmm0, [c_0p5]
    addsd xmm0, [c_truth1d]
    movsd [k_z], xmm0
    movsd [tmp_f], xmm0
    call passo1d
    movsd xmm0, [tmp_f]
    subsd xmm0, [c_truth1d]
    mulsd xmm0, xmm0
    addsd xmm0, [st1_rmse_bruto]
    movsd [st1_rmse_bruto], xmm0
    movsd xmm0, [k_x]
    subsd xmm0, [c_truth1d]
    mulsd xmm0, xmm0
    addsd xmm0, [st1_rmse_filt]
    movsd [st1_rmse_filt], xmm0
    movsd xmm0, [st1_nis_medio]
    addsd xmm0, [k_nis]
    movsd [st1_nis_medio], xmm0
    movsd xmm0, [st1_inov_media]
    addsd xmm0, [k_y]
    movsd [st1_inov_media], xmm0
    inc rbx
    jmp .loop
.fim:
    cvtsi2sd xmm7, r12
    movsd xmm0, [st1_rmse_bruto]
    divsd xmm0, xmm7
    sqrtsd xmm0, xmm0
    movsd [st1_rmse_bruto], xmm0
    movsd xmm0, [st1_rmse_filt]
    divsd xmm0, xmm7
    sqrtsd xmm0, xmm0
    movsd [st1_rmse_filt], xmm0
    movsd xmm0, [st1_nis_medio]
    divsd xmm0, xmm7
    movsd [st1_nis_medio], xmm0
    movsd xmm0, [st1_inov_media]
    divsd xmm0, xmm7
    movsd [st1_inov_media], xmm0
    add rsp, 16
    pop r12
    pop rbx
    pop rbp
    ret

section .bss
parse_ok:   resq 1
res_a: resq 1
res_b: resq 1
res_c: resq 1
res_d: resq 1
res_e: resq 1
res_f: resq 1
res_g: resq 1
res_h: resq 1

section .text

; ---------------------------------------------------------------- parsing
; arg_double(edi=índice) -> xmm0, [parse_ok]=1/0
arg_double:
    push rbp
    mov rbp, rsp
    push rbx
    sub rsp, 24
    mov qword [parse_ok], 0
    movsxd rax, edi
    cmp rax, [g_argc]
    jae .fim
    mov rcx, [g_argv]
    mov rbx, [rcx+rax*8]
    mov rdi, rbx
    lea rsi, [rsp]
    call strtod wrt ..plt
    mov rax, [rsp]
    cmp rax, rbx
    je .fim
    cmp byte [rax], 0
    jne .fim
    mov qword [parse_ok], 1
.fim:
    add rsp, 24
    pop rbx
    pop rbp
    ret

; arg_long(edi=índice) -> rax, [parse_ok]=1/0
arg_long:
    push rbp
    mov rbp, rsp
    push rbx
    sub rsp, 24
    mov qword [parse_ok], 0
    movsxd rax, edi
    cmp rax, [g_argc]
    jae .fim_zero
    mov rcx, [g_argv]
    mov rbx, [rcx+rax*8]
    mov rdi, rbx
    lea rsi, [rsp]
    mov edx, 10
    call strtol wrt ..plt
    mov rcx, [rsp]
    cmp rcx, rbx
    je .fim
    cmp byte [rcx], 0
    jne .fim
    mov qword [parse_ok], 1
    jmp .fim
.fim_zero:
    xor eax, eax
.fim:
    add rsp, 24
    pop rbx
    pop rbp
    ret

; ---------------------------------------------------------------- testes
; check_close(rdi=nome, xmm0=obtido, xmm1=esperado, xmm2=tolerância)
check_close:
    push rbp
    mov rbp, rsp
    push rbx
    sub rsp, 24
    mov rbx, rdi
    movsd [rsp], xmm0
    movsd [rsp+8], xmm1
    inc qword [test_total]
    subsd xmm0, xmm1
    andpd xmm0, [absmask]
    comisd xmm0, xmm2
    jbe .ok
    inc qword [test_fails]
    lea rdi, [fmt_falha]
    mov rsi, rbx
    movsd xmm0, [rsp]
    movsd xmm1, [rsp+8]
    mov eax, 2
    call printf wrt ..plt
    jmp .fim
.ok:
    lea rdi, [fmt_ok]
    mov rsi, rbx
    xor eax, eax
    call printf wrt ..plt
.fim:
    add rsp, 24
    pop rbx
    pop rbp
    ret

; check_lt(rdi=nome, xmm0=a, xmm1=b): exige a < b
check_lt:
    push rbp
    mov rbp, rsp
    push rbx
    sub rsp, 24
    mov rbx, rdi
    movsd [rsp], xmm0
    movsd [rsp+8], xmm1
    inc qword [test_total]
    comisd xmm0, xmm1
    jb .ok
    inc qword [test_fails]
    lea rdi, [fmt_falha]
    mov rsi, rbx
    movsd xmm0, [rsp]
    movsd xmm1, [rsp+8]
    mov eax, 2
    call printf wrt ..plt
    jmp .fim
.ok:
    lea rdi, [fmt_ok]
    mov rsi, rbx
    xor eax, eax
    call printf wrt ..plt
.fim:
    add rsp, 24
    pop rbx
    pop rbp
    ret

; check_true(rdi=nome, esi=condição)
check_true:
    push rbp
    mov rbp, rsp
    push rbx
    sub rsp, 8
    mov rbx, rdi
    inc qword [test_total]
    test esi, esi
    jnz .ok
    inc qword [test_fails]
    lea rdi, [fmt_falha_b]
    mov rsi, rbx
    xor eax, eax
    call printf wrt ..plt
    jmp .fim
.ok:
    lea rdi, [fmt_ok]
    mov rsi, rbx
    xor eax, eax
    call printf wrt ..plt
.fim:
    add rsp, 8
    pop rbx
    pop rbp
    ret

section .rodata
fmt_passo1: db "passo 1D: x=%.6f P=%.6f q=%.6f z=%.6f r=%.6f", 10, 0
fmt_passo2: db "  predição:  x-=%.6f  P-=%.6f", 10, 0
fmt_passo3: db "  inovação:  y=%.6f  S=%.6f  NIS=%.6f", 10, 0
fmt_passo4: db "  ganho:     K=%.6f", 10, 0
fmt_passo5: db "  atualizado: x=%.6f  P=%.6f (Joseph)", 10, 0
fmt_seq_cab: db "sequência 1D: x0=0 P0=1 q=%.6f r=%.6f", 10, 0
fmt_seq_col: db "  k     z         K         x         P         y         NIS", 10, 0
fmt_seq_row: db "  %-3ld %.6f  %.6f  %.6f  %.6f  %+.6f  %.6f", 10, 0
fmt_seq_fim: db "  final: x=%.6f P=%.6f", 10, 0
fmt_ric1: db "riccati 1D: q=%.6f r=%.6f", 10, 0
fmt_ric2: db "  P- estacionário = %.10f", 10, 0
fmt_ric3: db "  K estacionário  = %.10f", 10, 0
fmt_ric4: db "  P estacionário  = %.10f", 10, 0
fmt_ric5: db "  iteração (2000 passos desde P=10): P=%.10f K=%.10f", 10, 0
fmt_sim1: db "simula 1D: constante verdadeira 3.000000, n=%ld, seed=%ld, q=0.001, r=0.25", 10, 0
fmt_sim2: db "  estimativa final x=%.6f  P=%.6f  K=%.6f", 10, 0
fmt_sim3: db "  RMSE medidas=%.6f  RMSE filtrado=%.6f", 10, 0
fmt_sim4: db "  NIS médio=%.6f (esperado ~1)  inovação média=%+.6f (esperado ~0)", 10, 0
fmt_cv1: db "cv 2D: velocidade constante verdadeira 1.5, dt=0.5, q=0.05, r=0.25, n=%ld, seed=%ld", 10, 0
fmt_cv_col: db "  k   t      verdade   z         posição   velocidade  K0        K1        NIS", 10, 0
fmt_cv_row: db "  %-3ld %.1f    %.4f    %.6f  %.6f  %.6f    %.6f  %.6f  %.6f", 10, 0
fmt_cv_fim1: db "  final: posição=%.6f (verdade %.6f) velocidade=%.6f (verdade 1.500000)", 10, 0
fmt_cv_fim2: db "  P final: [[%.6f, %.6f], [%.6f, %.6f]]  K=(%.6f, %.6f)", 10, 0
fmt_cv_fim3: db "  RMSE medidas=%.6f  RMSE filtrado=%.6f  RMSE suavizado (RTS)=%.6f", 10, 0
fmt_cv_fim4: db "  NIS médio=%.6f (esperado ~1)  inovação média=%+.6f (esperado ~0)", 10, 0
fmt_suav1: db "suavizador RTS sobre o cenário CV: n=%ld, seed=%ld", 10, 0
fmt_suav_col: db "  k   verdade   filtrado  suavizado  v_filtrada  v_suavizada  P00_filt  P00_suav", 10, 0
fmt_suav_row: db "  %-3ld %.4f    %.6f  %.6f   %.6f    %.6f     %.6f  %.6f", 10, 0
fmt_suav_fim: db "  RMSE filtrado=%.6f  RMSE suavizado=%.6f  (último ponto: suavizado = filtrado)", 10, 0
str_demo1: db "==============================================================", 0
str_demo2: db " ARA 369 — Teoria da estimação / filtro de Kalman (Assembly)", 0
str_demo3: db " O estado, estimado", 0
str_demo4: db "==============================================================", 0
str_demo5: db "[1] Um passo 1D: x=0, P=1, q=0, z=2, r=1", 0
str_demo6: db "[2] Dez medidas em torno de 1 (q=0.01, r=0.25)", 0
str_demo7: db "[3] Regime estacionário (Riccati): q=0.01, r=1", 0
fmt_demo_ric: db "    P-=%.10f  K=%.10f  P=%.10f", 10, 0
str_demo8: db "    com q=r=1: P-=1.6180339887 (razão áurea), K=P=0.6180339887", 0
str_demo9: db "[4] Rastreio CV 2D: 60 passos, dt=0.5, velocidade verdadeira 1.5", 0
str_demo10: db "[5] Constante 3.0 estimada de 200 medidas ruidosas (seed 42)", 0
str_demo11: db "Leitura: K pesa a medida contra a predição; P encolhe com", 0
str_demo12: db "evidência e cresce com q; NIS médio perto de 1 indica modelo", 0
str_demo13: db "calibrado; o RTS usa o futuro e corta o RMSE quase pela metade.", 0

section .text

; imprime ajuda; retorna 0
cmd_ajuda:
    push rbp
    mov rbp, rsp
    lea rdi, [str_ajuda1]
    call puts wrt ..plt
    lea rdi, [str_ajuda2]
    call puts wrt ..plt
    lea rdi, [str_ajuda3]
    call puts wrt ..plt
    lea rdi, [str_ajuda4]
    call puts wrt ..plt
    lea rdi, [str_ajuda5]
    call puts wrt ..plt
    lea rdi, [str_ajuda6]
    call puts wrt ..plt
    lea rdi, [str_ajuda7]
    call puts wrt ..plt
    lea rdi, [str_ajuda8]
    call puts wrt ..plt
    lea rdi, [str_ajuda9]
    call puts wrt ..plt
    lea rdi, [str_ajuda10]
    call puts wrt ..plt
    lea rdi, [str_ajuda11]
    call puts wrt ..plt
    lea rdi, [str_ajuda12]
    call puts wrt ..plt
    lea rdi, [str_ajuda13]
    call puts wrt ..plt
    lea rdi, [str_ajuda14]
    call puts wrt ..plt
    xor eax, eax
    pop rbp
    ret

; erro de parâmetro: imprime e retorna 2 em eax
erro_param:
    push rbp
    mov rbp, rsp
    lea rdi, [str_erro_param]
    call puts wrt ..plt
    mov eax, 2
    pop rbp
    ret

; lê n/seed opcionais (índices 2,3) com padrões em rdi/rsi -> eax 0 ok, 2 erro
ler_n_seed:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov rbx, rdi               ; n padrão
    mov r12, rsi               ; seed padrão
    cmp qword [g_argc], 3
    jb .padrao
    mov edi, 2
    call arg_long
    cmp qword [parse_ok], 0
    je .erro
    mov rbx, rax
    cmp qword [g_argc], 4
    jb .padrao
    mov edi, 3
    call arg_long
    cmp qword [parse_ok], 0
    je .erro
    mov r12, rax
.padrao:
    cmp rbx, 2
    jl .erro
    cmp rbx, MAXN
    jg .erro
    mov [sim_n], rbx
    mov [sim_seed], r12
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

cmd_passo:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    cmp qword [g_argc], 7
    jb .erro
    mov edi, 2
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_x], xmm0
    movsd [tmp_f], xmm0
    comisd xmm0, xmm0
    jp .erro
    mov edi, 3
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_P], xmm0
    movsd [tmp_g], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 4
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_q], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 5
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_z], xmm0
    comisd xmm0, xmm0
    jp .erro
    mov edi, 6
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_r], xmm0
    comisd xmm0, [c_0]
    jbe .erro
    call passo1d
    lea rdi, [fmt_passo1]
    movsd xmm0, [tmp_f]
    movsd xmm1, [tmp_g]
    movsd xmm2, [k_q]
    movsd xmm3, [k_z]
    movsd xmm4, [k_r]
    mov eax, 5
    call printf wrt ..plt
    lea rdi, [fmt_passo2]
    movsd xmm0, [tmp_f]
    movsd xmm1, [k_Pprior]
    mov eax, 2
    call printf wrt ..plt
    lea rdi, [fmt_passo3]
    movsd xmm0, [k_y]
    movsd xmm1, [k_S]
    movsd xmm2, [k_nis]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [fmt_passo4]
    movsd xmm0, [k_K]
    mov eax, 1
    call printf wrt ..plt
    lea rdi, [fmt_passo5]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    mov eax, 2
    call printf wrt ..plt
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

; tabela da sequência fixa; espera k_q/k_r; reinicia x=0, P=1
sequência_table:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    lea rdi, [fmt_seq_col]
    xor eax, eax
    call printf wrt ..plt
    xor ebx, ebx
.loop:
    cmp rbx, N_ZS
    jae .fim_loop
    lea rax, [zs_fixas]
    movsd xmm0, [rax+rbx*8]
    movsd [k_z], xmm0
    call passo1d
    lea rdi, [fmt_seq_row]
    lea rsi, [rbx+1]
    movsd xmm0, [k_z]
    movsd xmm1, [k_K]
    movsd xmm2, [k_x]
    movsd xmm3, [k_P]
    movsd xmm4, [k_y]
    movsd xmm5, [k_nis]
    mov eax, 6
    call printf wrt ..plt
    inc rbx
    jmp .loop
.fim_loop:
    lea rdi, [fmt_seq_fim]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    mov eax, 2
    call printf wrt ..plt
    pop r12
    pop rbx
    pop rbp
    ret

cmd_sequencia:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    movsd xmm0, [tol_1e2]
    movsd [k_q], xmm0
    movsd xmm0, [c_0p25]
    movsd [k_r], xmm0
    cmp qword [g_argc], 3
    jb .roda
    mov edi, 2
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_q], xmm0
    comisd xmm0, [c_0]
    jb .erro
    cmp qword [g_argc], 4
    jb .roda
    mov edi, 3
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_r], xmm0
    comisd xmm0, [c_0]
    jbe .erro
.roda:
    lea rdi, [fmt_seq_cab]
    movsd xmm0, [k_q]
    movsd xmm1, [k_r]
    mov eax, 2
    call printf wrt ..plt
    call sequência_table
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

cmd_riccati:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    cmp qword [g_argc], 4
    jb .erro
    mov edi, 2
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [r_q], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 3
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [r_r], xmm0
    comisd xmm0, [c_0]
    jbe .erro
    call riccati_calc
    ; iteração de conferência: 2000 passos desde P=10, z=x (só P importa)
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_z], xmm0
    movsd xmm0, [r_q]
    movsd [k_q], xmm0
    movsd xmm0, [r_r]
    movsd [k_r], xmm0
    mov rax, 0x4024000000000000   ; 10.0
    mov [k_P], rax
    mov ebx, 2000
.iter:
    call passo1d
    dec ebx
    jnz .iter
    lea rdi, [fmt_ric1]
    movsd xmm0, [r_q]
    movsd xmm1, [r_r]
    mov eax, 2
    call printf wrt ..plt
    lea rdi, [fmt_ric2]
    movsd xmm0, [r_Pprior]
    mov eax, 1
    call printf wrt ..plt
    lea rdi, [fmt_ric3]
    movsd xmm0, [r_K]
    mov eax, 1
    call printf wrt ..plt
    lea rdi, [fmt_ric4]
    movsd xmm0, [r_Ppost]
    mov eax, 1
    call printf wrt ..plt
    lea rdi, [fmt_ric5]
    movsd xmm0, [k_P]
    movsd xmm1, [k_K]
    mov eax, 2
    call printf wrt ..plt
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

print_simula_resumo:
    push rbp
    mov rbp, rsp
    lea rdi, [fmt_sim2]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    movsd xmm2, [k_K]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [fmt_sim3]
    movsd xmm0, [st1_rmse_bruto]
    movsd xmm1, [st1_rmse_filt]
    mov eax, 2
    call printf wrt ..plt
    lea rdi, [fmt_sim4]
    movsd xmm0, [st1_nis_medio]
    movsd xmm1, [st1_inov_media]
    mov eax, 2
    call printf wrt ..plt
    pop rbp
    ret

cmd_simula:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov edi, 200
    mov esi, 42
    call ler_n_seed
    test eax, eax
    jnz .fim
    call run_simula1d
    lea rdi, [fmt_sim1]
    mov rsi, [sim_n]
    mov rdx, [sim_seed]
    xor eax, eax
    call printf wrt ..plt
    call print_simula_resumo
    xor eax, eax
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

print_cv_resumo:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov rbx, [sim_n]
    dec rbx
    lea rdi, [fmt_cv_fim1]
    movsd xmm0, [cv_p]
    lea rax, [h_verd]
    movsd xmm1, [rax+rbx*8]
    movsd xmm2, [cv_v]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [fmt_cv_fim2]
    movsd xmm0, [cv_P00]
    movsd xmm1, [cv_P01]
    movsd xmm2, [cv_P10]
    movsd xmm3, [cv_P11]
    movsd xmm4, [cv_K0]
    movsd xmm5, [cv_K1]
    mov eax, 6
    call printf wrt ..plt
    lea rdi, [fmt_cv_fim3]
    movsd xmm0, [st_rmse_bruto]
    movsd xmm1, [st_rmse_filt]
    movsd xmm2, [st_rmse_suav]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [fmt_cv_fim4]
    movsd xmm0, [st_nis_medio]
    movsd xmm1, [st_inov_media]
    mov eax, 2
    call printf wrt ..plt
    pop r12
    pop rbx
    pop rbp
    ret

cmd_cv:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov edi, 60
    mov esi, 369
    call ler_n_seed
    test eax, eax
    jnz .fim
    call run_cv
    lea rdi, [fmt_cv1]
    mov rsi, [sim_n]
    mov rdx, [sim_seed]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [fmt_cv_col]
    xor eax, eax
    call printf wrt ..plt
    xor ebx, ebx
.loop:
    cmp rbx, [sim_n]
    jae .fim_loop
    ; imprime todos se n<=70; senão de 10 em 10 e o último
    cmp qword [sim_n], 70
    jbe .imprime
    lea rax, [rbx+1]
    cmp rax, [sim_n]
    je .imprime
    mov rax, rbx
    xor edx, edx
    mov ecx, 10
    div rcx
    test rdx, rdx
    jnz .proximo
.imprime:
    ; NIS = (z-pp)^2/(Pp00+r)
    lea rax, [h_z]
    movsd xmm6, [rax+rbx*8]
    lea rax, [h_pp]
    subsd xmm6, [rax+rbx*8]
    mulsd xmm6, xmm6
    lea rax, [h_Pp00]
    movsd xmm7, [rax+rbx*8]
    addsd xmm7, [c_r_cv]
    divsd xmm6, xmm7
    movsd [tmp_f], xmm6
    ; K0/K1 do passo: Pp00/S e Pp10/S
    lea rax, [h_Pp00]
    movsd xmm4, [rax+rbx*8]
    divsd xmm4, xmm7
    lea rax, [h_Pp10]
    movsd xmm5, [rax+rbx*8]
    divsd xmm5, xmm7
    lea rdi, [fmt_cv_row]
    lea rsi, [rbx+1]
    lea rax, [h_t]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_verd]
    movsd xmm1, [rax+rbx*8]
    lea rax, [h_z]
    movsd xmm2, [rax+rbx*8]
    lea rax, [h_p]
    movsd xmm3, [rax+rbx*8]
    ; xmm4=K0 já; velocidade vai em xmm? ordem do formato:
    ; k, t, verdade, z, posição, velocidade, K0, K1, NIS
    movsd xmm6, xmm5           ; K1 temporário
    lea rax, [h_v]
    movsd xmm5, [rax+rbx*8]    ; velocidade
    movsd xmm7, xmm6           ; K1
    movsd xmm6, xmm4           ; K0
    movsd xmm4, xmm5           ; velocidade -> 5º double
    movsd xmm5, xmm6           ; K0 -> 6º
    movsd xmm6, xmm7           ; K1 -> 7º
    movsd xmm7, [tmp_f]        ; NIS -> 8º
    mov eax, 8
    call printf wrt ..plt
.proximo:
    inc rbx
    jmp .loop
.fim_loop:
    call print_cv_resumo
    xor eax, eax
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

cmd_suaviza:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov edi, 60
    mov esi, 369
    call ler_n_seed
    test eax, eax
    jnz .fim
    call run_cv
    lea rdi, [fmt_suav1]
    mov rsi, [sim_n]
    mov rdx, [sim_seed]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [fmt_suav_col]
    xor eax, eax
    call printf wrt ..plt
    xor ebx, ebx
.loop:
    cmp rbx, [sim_n]
    jae .fim_loop
    cmp rbx, 5
    jb .imprime
    lea rax, [rbx+1]
    cmp rax, [sim_n]
    jne .proximo
.imprime:
    lea rdi, [fmt_suav_row]
    lea rsi, [rbx+1]
    lea rax, [h_verd]
    movsd xmm0, [rax+rbx*8]
    lea rax, [h_p]
    movsd xmm1, [rax+rbx*8]
    lea rax, [h_ps]
    movsd xmm2, [rax+rbx*8]
    lea rax, [h_v]
    movsd xmm3, [rax+rbx*8]
    lea rax, [h_vs]
    movsd xmm4, [rax+rbx*8]
    lea rax, [h_P00]
    movsd xmm5, [rax+rbx*8]
    lea rax, [h_Ps00]
    movsd xmm6, [rax+rbx*8]
    mov eax, 7
    call printf wrt ..plt
.proximo:
    inc rbx
    jmp .loop
.fim_loop:
    lea rdi, [fmt_suav_fim]
    movsd xmm0, [st_rmse_filt]
    movsd xmm1, [st_rmse_suav]
    mov eax, 2
    call printf wrt ..plt
    xor eax, eax
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

cmd_demo:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    lea rdi, [str_demo1]
    call puts wrt ..plt
    lea rdi, [str_demo2]
    call puts wrt ..plt
    lea rdi, [str_demo3]
    call puts wrt ..plt
    lea rdi, [str_demo4]
    call puts wrt ..plt
    lea rdi, [str_demo5]
    call puts wrt ..plt
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd [k_r], xmm0
    movsd xmm0, [c_2]
    movsd [k_z], xmm0
    call passo1d
    lea rdi, [fmt_passo3]
    movsd xmm0, [k_y]
    movsd xmm1, [k_S]
    movsd xmm2, [k_nis]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [fmt_passo4]
    movsd xmm0, [k_K]
    mov eax, 1
    call printf wrt ..plt
    lea rdi, [fmt_passo5]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    mov eax, 2
    call printf wrt ..plt
    lea rdi, [str_demo6]
    call puts wrt ..plt
    movsd xmm0, [tol_1e2]
    movsd [k_q], xmm0
    movsd xmm0, [c_0p25]
    movsd [k_r], xmm0
    call sequência_table
    lea rdi, [str_demo7]
    call puts wrt ..plt
    movsd xmm0, [tol_1e2]
    movsd [r_q], xmm0
    movsd xmm0, [c_1]
    movsd [r_r], xmm0
    call riccati_calc
    lea rdi, [fmt_demo_ric]
    movsd xmm0, [r_Pprior]
    movsd xmm1, [r_K]
    movsd xmm2, [r_Ppost]
    mov eax, 3
    call printf wrt ..plt
    lea rdi, [str_demo8]
    call puts wrt ..plt
    lea rdi, [str_demo9]
    call puts wrt ..plt
    mov qword [sim_n], 60
    mov qword [sim_seed], 369
    call run_cv
    call print_cv_resumo
    lea rdi, [str_demo10]
    call puts wrt ..plt
    mov qword [sim_n], 200
    mov qword [sim_seed], 42
    call run_simula1d
    call print_simula_resumo
    lea rdi, [str_demo11]
    call puts wrt ..plt
    lea rdi, [str_demo12]
    call puts wrt ..plt
    lea rdi, [str_demo13]
    call puts wrt ..plt
    xor eax, eax
    pop r12
    pop rbx
    pop rbp
    ret

section .rodata
c_gx0:      dq 70.0
c_gxscale:  dq 24.0
c_gy0:      dq 400.0
c_gyscale:  dq 7.291666666666667
svg_1: db `<svg xmlns="http://www.w3.org/2000/svg" width="820" height="460" viewBox="0 0 820 460" role="img" aria-label="Rastreio Kalman CV: verdade, medidas, filtrado e suavizado">`, 0
svg_2: db `<rect x="0" y="0" width="820" height="460" fill="#04140a"/>`, 0
svg_3: db `<text x="70" y="30" font-family="monospace" font-size="17" fill="#8aff80">ARA 369 — rastreio velocidade constante (60 passos, dt=0,5)</text>`, 0
svg_4: db `<text x="70" y="430" font-family="monospace" font-size="12" fill="#5da864">tempo (s) — grade do osciloscópio: 10 x 10 divisões</text>`, 0
svg_5: db `<text x="14" y="60" font-family="monospace" font-size="12" fill="#5da864">posição</text>`, 0
fmt_svg_vline: db `<line x1="%ld" y1="50" x2="%ld" y2="400" stroke="#14401f" stroke-width="1"/>`, 10, 0
fmt_svg_hline: db `<line x1="70" y1="%ld" x2="790" y2="%ld" stroke="#14401f" stroke-width="1"/>`, 10, 0
svg_moldura: db `<rect x="70" y="50" width="720" height="350" fill="none" stroke="#2e7d3b" stroke-width="2"/>`, 0
fmt_poly_open: db `<polyline fill="none" stroke="%s" stroke-width="%s" %s points="`, 0
fmt_ponto: db `%.1f,%.1f `, 0
svg_poly_close: db `"/>`, 0
fmt_circulo: db `<circle cx="%.1f" cy="%.1f" r="2.4" fill="#c8e6c9" fill-opacity="0.55"/>`, 10, 0
svg_leg1: db `<line x1="540" y1="66" x2="576" y2="66" stroke="#ffb000" stroke-width="2"/><text x="582" y="70" font-family="monospace" font-size="12" fill="#ffb000">verdade</text>`, 0
svg_leg2: db `<line x1="540" y1="86" x2="576" y2="86" stroke="#39d353" stroke-width="2.5"/><text x="582" y="90" font-family="monospace" font-size="12" fill="#39d353">filtrado</text>`, 0
svg_leg3: db `<line x1="540" y1="106" x2="576" y2="106" stroke="#e8ffe8" stroke-width="1.6" stroke-dasharray="5,3"/><text x="582" y="110" font-family="monospace" font-size="12" fill="#e8ffe8">suavizado RTS</text>`, 0
svg_leg4: db `<circle cx="558" cy="124" r="2.4" fill="#c8e6c9" fill-opacity="0.55"/><text x="582" y="128" font-family="monospace" font-size="12" fill="#c8e6c9">medidas</text>`, 0
svg_fim: db `</svg>`, 0
cor_verdade: db "#ffb000", 0
cor_filtrado: db "#39d353", 0
cor_suav: db "#e8ffe8", 0
larg_2: db "2", 0
larg_25: db "2.5", 0
larg_16: db "1.6", 0
dash_nada: db "", 0
dash_rts: db `stroke-dasharray="5,3"`, 0

section .text

; print_polyline(rdi=vetor de posições, rsi=cor, rdx=largura, rcx=dash)
print_polyline:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    sub rsp, 8
    mov r12, rdi               ; vetor
    mov r13, rcx
    lea rdi, [fmt_poly_open]
    ; rsi=cor, rdx=largura já; rcx=dash
    xor eax, eax
    call printf wrt ..plt
    xor ebx, ebx
.loop:
    cmp rbx, [sim_n]
    jae .fim_loop
    lea rax, [h_t]
    movsd xmm0, [rax+rbx*8]
    mulsd xmm0, [c_gxscale]
    addsd xmm0, [c_gx0]
    movsd xmm1, [r12+rbx*8]
    mulsd xmm1, [c_gyscale]
    movsd xmm2, [c_gy0]
    subsd xmm2, xmm1
    movsd xmm1, xmm2
    lea rdi, [fmt_ponto]
    mov eax, 2
    call printf wrt ..plt
    inc rbx
    jmp .loop
.fim_loop:
    lea rdi, [svg_poly_close]
    call puts wrt ..plt
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

cmd_grafico:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov qword [sim_n], 60
    mov qword [sim_seed], 369
    call run_cv
    lea rdi, [svg_1]
    call puts wrt ..plt
    lea rdi, [svg_2]
    call puts wrt ..plt
    lea rdi, [svg_3]
    call puts wrt ..plt
    ; grade vertical: x=70..790 passo 72
    mov ebx, 70
.vloop:
    cmp ebx, 790
    jg .v_fim
    lea rdi, [fmt_svg_vline]
    movsxd rsi, ebx
    movsxd rdx, ebx
    xor eax, eax
    call printf wrt ..plt
    add ebx, 72
    jmp .vloop
.v_fim:
    mov ebx, 50
.hloop:
    cmp ebx, 400
    jg .h_fim
    lea rdi, [fmt_svg_hline]
    movsxd rsi, ebx
    movsxd rdx, ebx
    xor eax, eax
    call printf wrt ..plt
    add ebx, 35
    jmp .hloop
.h_fim:
    lea rdi, [svg_moldura]
    call puts wrt ..plt
    ; medidas como pontos
    xor ebx, ebx
.cloop:
    cmp rbx, [sim_n]
    jae .c_fim
    lea rax, [h_t]
    movsd xmm0, [rax+rbx*8]
    mulsd xmm0, [c_gxscale]
    addsd xmm0, [c_gx0]
    lea rax, [h_z]
    movsd xmm1, [rax+rbx*8]
    mulsd xmm1, [c_gyscale]
    movsd xmm2, [c_gy0]
    subsd xmm2, xmm1
    movsd xmm1, xmm2
    lea rdi, [fmt_circulo]
    mov eax, 2
    call printf wrt ..plt
    inc rbx
    jmp .cloop
.c_fim:
    lea rdi, [h_verd]
    lea rsi, [cor_verdade]
    lea rdx, [larg_2]
    lea rcx, [dash_nada]
    call print_polyline
    lea rdi, [h_p]
    lea rsi, [cor_filtrado]
    lea rdx, [larg_25]
    lea rcx, [dash_nada]
    call print_polyline
    lea rdi, [h_ps]
    lea rsi, [cor_suav]
    lea rdx, [larg_16]
    lea rcx, [dash_rts]
    call print_polyline
    lea rdi, [svg_leg1]
    call puts wrt ..plt
    lea rdi, [svg_leg2]
    call puts wrt ..plt
    lea rdi, [svg_leg3]
    call puts wrt ..plt
    lea rdi, [svg_leg4]
    call puts wrt ..plt
    lea rdi, [svg_5]
    call puts wrt ..plt
    lea rdi, [svg_4]
    call puts wrt ..plt
    lea rdi, [svg_fim]
    call puts wrt ..plt
    xor eax, eax
    pop r12
    pop rbx
    pop rbp
    ret

section .rodata
fmt_json_passo: db `{"x": %.6f, "P": %.6f, "K": %.6f, "inovacao": %.6f, "S": %.6f, "NIS": %.6f, "P_prior": %.6f}`, 10, 0
fmt_json_ric: db `{"q": %.6f, "r": %.6f, "P_prior": %.10f, "K": %.10f, "P": %.10f}`, 10, 0
fmt_json_sim: db `{"n": %ld, "seed": %ld, "verdade": 3.0, "x": %.6f, "P": %.6f, "K": %.6f, "rmse_medidas": %.6f, "rmse_filtrado": %.6f, "nis_medio": %.6f, "inovacao_media": %.6f}`, 10, 0
fmt_json_cv_ini: db `{"n": %ld, "seed": %ld, "dt": 0.5, "velocidade_verdadeira": 1.5, "posicao_final": %.6f, "velocidade_final": %.6f, "rmse_medidas": %.6f, "rmse_filtrado": %.6f, "rmse_suavizado": %.6f, "nis_medio": %.6f, "inovacao_media": %.6f, "K": [%.6f, %.6f], `, 0
fmt_json_resumo: db `{"projeto": "ARA 369", "slogan": "O estado, estimado", "linguagem": "Assembly x86-64 (NASM)", "riccati_q001_r1": {"P_prior": %.10f, "K": %.10f, "P": %.10f}, "cv": {"n": 60, "seed": 369, "rmse_medidas": %.6f, "rmse_filtrado": %.6f, "rmse_suavizado": %.6f, "nis_medio": %.6f, "velocidade_final": %.6f}, "simula": {"n": 200, "seed": 42, "x": %.6f, "rmse_medidas": %.6f, "rmse_filtrado": %.6f, "nis_medio": %.6f}}`, 10, 0
str_json_t: db `"t": `, 0
str_json_verd: db `, "verdade": `, 0
str_json_z: db `, "medidas": `, 0
str_json_p: db `, "filtrado": `, 0
str_json_ps: db `, "suavizado": `, 0
str_json_fim: db `}`, 0
fmt_json_num: db `%.6f`, 0
str_virgula: db `, `, 0
str_abre: db `[`, 0
str_fecha: db `]`, 0

section .text

; print_json_series(rdi=vetor): [v, v, ...] com sim_n elementos
print_json_series:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [str_abre]
    xor eax, eax
    call printf wrt ..plt
    xor ebx, ebx
.loop:
    cmp rbx, [sim_n]
    jae .fim_loop
    test rbx, rbx
    jz .sem_virgula
    lea rdi, [str_virgula]
    xor eax, eax
    call printf wrt ..plt
.sem_virgula:
    lea rdi, [fmt_json_num]
    movsd xmm0, [r12+rbx*8]
    mov eax, 1
    call printf wrt ..plt
    inc rbx
    jmp .loop
.fim_loop:
    lea rdi, [str_fecha]
    xor eax, eax
    call printf wrt ..plt
    pop r12
    pop rbx
    pop rbp
    ret

; n/seed opcionais do json (índices 3,4); padrões em rdi/rsi
ler_json_n_seed:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    cmp qword [g_argc], 4
    jb .padrao
    mov edi, 3
    call arg_long
    cmp qword [parse_ok], 0
    je .erro
    mov rbx, rax
    cmp qword [g_argc], 5
    jb .padrao
    mov edi, 4
    call arg_long
    cmp qword [parse_ok], 0
    je .erro
    mov r12, rax
.padrao:
    cmp rbx, 2
    jl .erro
    cmp rbx, MAXN
    jg .erro
    mov [sim_n], rbx
    mov [sim_seed], r12
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

cmd_json:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    cmp qword [g_argc], 3
    jb .erro
    mov rax, [g_argv]
    mov rbx, [rax+16]          ; argv[2]
    mov rdi, rbx
    lea rsi, [sub_resumo]
    call strcmp wrt ..plt
    test eax, eax
    jz .resumo
    mov rdi, rbx
    lea rsi, [sub_passo]
    call strcmp wrt ..plt
    test eax, eax
    jz .passo
    mov rdi, rbx
    lea rsi, [sub_riccati]
    call strcmp wrt ..plt
    test eax, eax
    jz .riccati
    mov rdi, rbx
    lea rsi, [sub_cv]
    call strcmp wrt ..plt
    test eax, eax
    jz .cv
    mov rdi, rbx
    lea rsi, [sub_simula]
    call strcmp wrt ..plt
    test eax, eax
    jz .simula
    jmp .erro
.resumo:
    movsd xmm0, [tol_1e2]
    movsd [r_q], xmm0
    movsd xmm0, [c_1]
    movsd [r_r], xmm0
    call riccati_calc
    movsd xmm0, [r_Pprior]
    movsd [res_a], xmm0
    movsd xmm0, [r_K]
    movsd [res_b], xmm0
    movsd xmm0, [r_Ppost]
    movsd [res_c], xmm0
    mov qword [sim_n], 60
    mov qword [sim_seed], 369
    call run_cv
    movsd xmm0, [st_rmse_bruto]
    movsd [res_d], xmm0
    movsd xmm0, [st_rmse_filt]
    movsd [res_e], xmm0
    movsd xmm0, [st_rmse_suav]
    movsd [res_f], xmm0
    movsd xmm0, [st_nis_medio]
    movsd [res_g], xmm0
    movsd xmm0, [cv_v]
    movsd [res_h], xmm0
    mov qword [sim_n], 200
    mov qword [sim_seed], 42
    call run_simula1d
    lea rdi, [fmt_json_resumo]
    movsd xmm0, [res_a]
    movsd xmm1, [res_b]
    movsd xmm2, [res_c]
    movsd xmm3, [res_d]
    movsd xmm4, [res_e]
    movsd xmm5, [res_f]
    movsd xmm6, [res_g]
    movsd xmm7, [res_h]
    ; doubles 9..12 vão na pilha (x, rmse_medidas, rmse_filtrado, nis)
    sub rsp, 32
    movsd xmm0, [k_x]
    movsd [rsp], xmm0
    movsd xmm0, [st1_rmse_bruto]
    movsd [rsp+8], xmm0
    movsd xmm0, [st1_rmse_filt]
    movsd [rsp+16], xmm0
    movsd xmm0, [st1_nis_medio]
    movsd [rsp+24], xmm0
    movsd xmm0, [res_a]
    mov eax, 8
    call printf wrt ..plt
    add rsp, 32
    xor eax, eax
    jmp .fim
.passo:
    cmp qword [g_argc], 8
    jb .erro
    mov edi, 3
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_x], xmm0
    comisd xmm0, xmm0
    jp .erro
    mov edi, 4
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_P], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 5
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_q], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 6
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_z], xmm0
    comisd xmm0, xmm0
    jp .erro
    mov edi, 7
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [k_r], xmm0
    comisd xmm0, [c_0]
    jbe .erro
    call passo1d
    lea rdi, [fmt_json_passo]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    movsd xmm2, [k_K]
    movsd xmm3, [k_y]
    movsd xmm4, [k_S]
    movsd xmm5, [k_nis]
    movsd xmm6, [k_Pprior]
    mov eax, 7
    call printf wrt ..plt
    xor eax, eax
    jmp .fim
.riccati:
    cmp qword [g_argc], 5
    jb .erro
    mov edi, 3
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [r_q], xmm0
    comisd xmm0, [c_0]
    jb .erro
    mov edi, 4
    call arg_double
    cmp qword [parse_ok], 0
    je .erro
    movsd [r_r], xmm0
    comisd xmm0, [c_0]
    jbe .erro
    call riccati_calc
    lea rdi, [fmt_json_ric]
    movsd xmm0, [r_q]
    movsd xmm1, [r_r]
    movsd xmm2, [r_Pprior]
    movsd xmm3, [r_K]
    movsd xmm4, [r_Ppost]
    mov eax, 5
    call printf wrt ..plt
    xor eax, eax
    jmp .fim
.simula:
    mov edi, 200
    mov esi, 42
    call ler_json_n_seed
    test eax, eax
    jnz .fim
    call run_simula1d
    lea rdi, [fmt_json_sim]
    mov rsi, [sim_n]
    mov rdx, [sim_seed]
    movsd xmm0, [k_x]
    movsd xmm1, [k_P]
    movsd xmm2, [k_K]
    movsd xmm3, [st1_rmse_bruto]
    movsd xmm4, [st1_rmse_filt]
    movsd xmm5, [st1_nis_medio]
    movsd xmm6, [st1_inov_media]
    mov eax, 7
    call printf wrt ..plt
    xor eax, eax
    jmp .fim
.cv:
    mov edi, 60
    mov esi, 369
    call ler_json_n_seed
    test eax, eax
    jnz .fim
    call run_cv
    lea rdi, [fmt_json_cv_ini]
    mov rsi, [sim_n]
    mov rdx, [sim_seed]
    movsd xmm0, [cv_p]
    movsd xmm1, [cv_v]
    movsd xmm2, [st_rmse_bruto]
    movsd xmm3, [st_rmse_filt]
    movsd xmm4, [st_rmse_suav]
    movsd xmm5, [st_nis_medio]
    movsd xmm6, [st_inov_media]
    movsd xmm7, [cv_K0]
    sub rsp, 16
    movsd xmm0, [cv_K1]
    movsd [rsp], xmm0
    movsd xmm0, [cv_p]
    mov eax, 8
    call printf wrt ..plt
    add rsp, 16
    lea rdi, [str_json_t]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [h_t]
    call print_json_series
    lea rdi, [str_json_verd]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [h_verd]
    call print_json_series
    lea rdi, [str_json_z]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [h_z]
    call print_json_series
    lea rdi, [str_json_p]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [h_p]
    call print_json_series
    lea rdi, [str_json_ps]
    xor eax, eax
    call printf wrt ..plt
    lea rdi, [h_ps]
    call print_json_series
    lea rdi, [str_json_fim]
    call puts wrt ..plt
    xor eax, eax
    jmp .fim
.erro:
    call erro_param
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

section .rodata
pagina_html:
db `<!DOCTYPE html>`, 10
db `<html lang="pt-BR"><head><meta charset="utf-8">`, 10
db `<meta name="viewport" content="width=device-width, initial-scale=1">`, 10
db `<title>ARA 369 — O estado, estimado</title>`, 10
db `<style>`, 10
db `body{background:#0b0f0b;color:#c8e6c9;font-family:"Courier New",monospace;margin:0;padding:24px}`, 10
db `.painel{max-width:900px;margin:0 auto;background:#111711;border:3px solid #2e3b2e;padding:20px 24px 24px}`, 10
db `.parafuso{color:#5a6b5a;font-size:18px}`, 10
db `.topo{display:flex;justify-content:space-between;align-items:flex-start;border-bottom:1px solid #2e3b2e;padding-bottom:10px}`, 10
db `h1{font-size:26px;letter-spacing:3px;margin:0;color:#8aff80;font-weight:normal}`, 10
db `.slogan{color:#ffb000;letter-spacing:2px;margin-top:4px}`, 10
db `.placa{border:1px solid #5a6b5a;padding:6px 10px;font-size:12px;color:#9db89d;text-align:right}`, 10
db `.tela{background:#04140a;border:6px solid #1c261c;margin:18px 0 6px;padding:8px}`, 10
db `canvas{display:block;width:100%;height:auto}`, 10
db `.rotulos{display:flex;gap:22px;font-size:12px;margin:8px 2px 0;flex-wrap:wrap}`, 10
db `.verde{color:#39d353}.ambar{color:#ffb000}.palido{color:#e8ffe8}.cinza{color:#9db89d}`, 10
db `.fileira{display:flex;gap:18px;flex-wrap:wrap;margin-top:18px}`, 10
db `.modulo{border:1px solid #2e3b2e;padding:12px 14px;flex:1;min-width:240px;background:#0e130e}`, 10
db `.modulo h2{font-size:13px;letter-spacing:2px;color:#8aff80;margin:0 0 10px;font-weight:normal}`, 10
db `label{font-size:12px;color:#9db89d;display:block;margin:6px 0 2px}`, 10
db `input{background:#04140a;color:#8aff80;border:1px solid #2e7d3b;font-family:inherit;padding:5px 7px;width:110px}`, 10
db `button{background:#1c261c;color:#8aff80;border:1px solid #2e7d3b;font-family:inherit;padding:6px 14px;cursor:pointer;margin-top:10px;letter-spacing:1px}`, 10
db `button:hover{background:#243324}`, 10
db `.leitura{font-size:13px;line-height:1.7;white-space:pre-wrap;word-break:break-word}`, 10
db `.botoes{display:flex;gap:26px;align-items:center;margin-top:16px;border-top:1px solid #2e3b2e;padding-top:14px}`, 10
db `.botao{width:44px;height:44px;border-radius:50%;background:#1c261c;border:2px solid #5a6b5a;position:relative}`, 10
db `.botao:after{content:"";position:absolute;left:50%;top:3px;width:2px;height:14px;background:#8aff80}`, 10
db `.legenda-botao{font-size:10px;color:#9db89d;text-align:center;margin-top:4px;letter-spacing:1px}`, 10
db `.rodape{font-size:11px;color:#5a6b5a;margin-top:16px;line-height:1.6}`, 10
db `a{color:#8aff80}`, 10
db `</style></head><body>`, 10
db `<div class="painel">`, 10
db `<div class="topo"><div><h1>ARA 369</h1><div class="slogan">O ESTADO, ESTIMADO</div></div>`, 10
db `<div class="placa">FILTRO DE KALMAN<br>ASSEMBLY x86-64 · NASM<br>allyxzs</div></div>`, 10
db `<div class="tela"><canvas id="tela" width="820" height="400"></canvas></div>`, 10
db `<div class="rotulos"><span class="ambar">— verdade</span><span class="verde">— filtrado</span><span class="palido">- - suavizado RTS</span><span class="cinza">· medidas</span><span class="cinza">CH1 · rastreio CV, dt=0,5 s</span></div>`, 10
db `<div class="fileira">`, 10
db `<div class="modulo"><h2>LEITURAS DO CENÁRIO CV</h2><div class="leitura" id="resumo">carregando…</div></div>`, 10
db `<div class="modulo"><h2>UM PASSO 1D</h2>`, 10
db `<label>x (estimativa)</label><input id="px" value="0"> <label>P (variância)</label><input id="pP" value="1">`, 10
db `<label>q (ruído do processo)</label><input id="pq" value="0.01"> <label>z (medida)</label><input id="pz" value="2">`, 10
db `<label>r (ruído da medida)</label><input id="pr" value="1"><br><button id="btnPasso">EXECUTAR PASSO</button>`, 10
db `<div class="leitura" id="saidaPasso"></div></div>`, 10
db `<div class="modulo"><h2>REGIME ESTACIONÁRIO (RICCATI)</h2>`, 10
db `<label>q</label><input id="rq" value="0.01"> <label>r</label><input id="rr" value="1"><br>`, 10
db `<button id="btnRiccati">CALCULAR GANHO</button><div class="leitura" id="saidaRiccati"></div></div>`, 10
db `</div>`, 10
db `<div class="botoes"><div><div class="botao"></div><div class="legenda-botao">GANHO K</div></div>`, 10
db `<div><div class="botao"></div><div class="legenda-botao">PROCESSO q</div></div>`, 10
db `<div><div class="botao"></div><div class="legenda-botao">MEDIDA r</div></div>`, 10
db `<div><div class="botao"></div><div class="legenda-botao">BASE DE TEMPO</div></div></div>`, 10
db `<div class="rodape">Núcleo matemático em Assembly x86-64 (SSE, forma de Joseph, suavizador RTS, LCG determinístico). Esta página e os números vêm do binário; o Python só despacha HTTP em 127.0.0.1:3690. API: <a href="/api/resumo">/api/resumo</a> · <a href="/api/cv">/api/cv</a> · <a href="/api/simula">/api/simula</a> · /api/passo?x=0&amp;P=1&amp;q=0&amp;z=2&amp;r=1 · /api/riccati?q=0.01&amp;r=1</div>`, 10
db `</div>`, 10
db `<script>`, 10
db `function desenha(d){var c=document.getElementById("tela"),g=c.getContext("2d");`, 10
db `g.fillStyle="#04140a";g.fillRect(0,0,820,400);g.strokeStyle="#14401f";g.lineWidth=1;`, 10
db `for(var i=0;i<=10;i++){g.beginPath();g.moveTo(60+i*72,20);g.lineTo(60+i*72,370);g.stroke();`, 10
db `g.beginPath();g.moveTo(60,20+i*35);g.lineTo(780,20+i*35);g.stroke();}`, 10
db `g.strokeStyle="#2e7d3b";g.lineWidth=2;g.strokeRect(60,20,720,350);`, 10
db `function X(t){return 60+t*24;} function Y(p){return 370-p*(350/48);}`, 10
db `g.fillStyle="rgba(200,230,201,0.55)";for(var i=0;i<d.t.length;i++){g.beginPath();g.arc(X(d.t[i]),Y(d.medidas[i]),2.4,0,7);g.fill();}`, 10
db `function linha(serie,cor,largura,tracejado){g.strokeStyle=cor;g.lineWidth=largura;g.setLineDash(tracejado||[]);g.beginPath();`, 10
db `for(var i=0;i<d.t.length;i++){var x=X(d.t[i]),y=Y(serie[i]);if(i===0)g.moveTo(x,y);else g.lineTo(x,y);}g.stroke();g.setLineDash([]);}`, 10
db `linha(d.verdade,"#ffb000",2);linha(d.filtrado,"#39d353",2.5);linha(d.suavizado,"#e8ffe8",1.6,[5,3]);`, 10
db `g.fillStyle="#5da864";g.font="12px monospace";g.fillText("posição",8,34);g.fillText("tempo (s)",700,392);}`, 10
db `fetch("/api/cv").then(function(r){return r.json();}).then(desenha);`, 10
db `fetch("/api/resumo").then(function(r){return r.json();}).then(function(d){`, 10
db `document.getElementById("resumo").textContent=`, 10
db `"RMSE medidas    "+d.cv.rmse_medidas.toFixed(6)+"\nRMSE filtrado   "+d.cv.rmse_filtrado.toFixed(6)+`, 10
db `"\nRMSE suavizado  "+d.cv.rmse_suavizado.toFixed(6)+"\nNIS médio       "+d.cv.nis_medio.toFixed(6)+`, 10
db `"\nvelocidade est. "+d.cv.velocidade_final.toFixed(6)+" (verdade 1.5)"+`, 10
db `"\nK estacionário  "+d.riccati_q001_r1.K.toFixed(10)+" (q=0.01, r=1)";});`, 10
db `document.getElementById("btnPasso").onclick=function(){var q="/api/passo?x="+px.value+"&P="+pP.value+"&q="+pq.value+"&z="+pz.value+"&r="+pr.value;`, 10
db `fetch(q).then(function(r){return r.json();}).then(function(d){saidaPasso.textContent=d.erro?("erro: "+d.erro):`, 10
db `("K="+d.K.toFixed(6)+"  x="+d.x.toFixed(6)+"  P="+d.P.toFixed(6)+"\ninovação="+d.inovação.toFixed(6)+"  NIS="+d.NIS.toFixed(6));});};`, 10
db `document.getElementById("btnRiccati").onclick=function(){var q="/api/riccati?q="+rq.value+"&r="+rr.value;`, 10
db `fetch(q).then(function(r){return r.json();}).then(function(d){saidaRiccati.textContent=d.erro?("erro: "+d.erro):`, 10
db `("P-="+d.P_prior.toFixed(10)+"\nK ="+d.K.toFixed(10)+"\nP ="+d.P.toFixed(10));});};`, 10
db `</script></body></html>`, 0

section .text
cmd_pagina:
    push rbp
    mov rbp, rsp
    lea rdi, [pagina_html]
    call puts wrt ..plt
    xor eax, eax
    pop rbp
    ret

section .rodata
e_u1: dq 0.6159433527
e_u2: dq 0.7518510628
e_u3: dq 0.7207385022
e_g1: dq 1.590959
e_gmedia: dq 0.006519
e_gvar: dq 0.996761
e_2_3: dq 0.6666666666666666
e_1_3: dq 0.3333333333333333
e_4_3: dq 1.3333333333333333
e_1_11: dq 0.09090909090909091
e_seq_x: dq 1.022940
e_seq_P: dq 0.046954
e_seq_K: dq 0.187817
e_phi: dq 1.6180339887
e_phi_inv: dq 0.6180339887
e_ric_Pp: dq 0.1051249220
e_ric_K: dq 0.0951249220
e_ric_K2: dq 0.4633249581
e_cv_rmse_b: dq 0.539432
e_cv_rmse_f: dq 0.277874
e_cv_rmse_s: dq 0.145036
e_cv_nis: dq 1.084486
e_cv_inov: dq 0.074084
e_cv_v: dq 1.580708
e_cv_p: dq 45.164559
e_cv_K0: dq 0.376107
e_cv_K1: dq 0.176620
e_cv_P00: dq 0.094027
e_cv_P11: dq 0.046987
e_cv_det: dq 0.002468
e_ps00: dq 0.081014
e_pf00: dq 0.208355
e_vs0: dq 1.387380
e_sim_x: dq 3.074633
e_sim_P: dq 0.015319
e_sim_K: dq 0.061277
e_sim_rb: dq 0.519445
e_sim_rf: dq 0.081380
e_sim_nis: dq 1.066753
e_sim_inov: dq 0.022762
c_0p001: dq 0.001
c_0p999: dq 0.999
c_1e6: dq 1000000.0
c_10: dq 10.0
c_5: dq 5.0
c_1e_5: dq 1.0e-5
c_20000: dq 20000.0
c_m6: dq -6.0
c_45: dq 45.0

t_u1: db "LCG seed 369: u1", 0
t_u2: db "LCG seed 369: u2", 0
t_u3: db "LCG seed 369: u3", 0
t_udet: db "LCG determinístico ao re-semear", 0
t_g1: db "gaussiana Irwin-Hall: primeiro valor seed 369", 0
t_gmedia: db "gaussiana: média de 20000 (seed 7)", 0
t_gvar: db "gaussiana: variância de 20000 (seed 7)", 0
t_gfaixa: db "gaussiana: valores em [-6,6]", 0
t_pK: db "passo A: K=0.5", 0
t_px: db "passo A: x=1", 0
t_pP: db "passo A: P=0.5 (Joseph)", 0
t_py: db "passo A: inovação y=2", 0
t_pS: db "passo A: S=2", 0
t_pnis: db "passo A: NIS=2", 0
t_joseph: db "Joseph = forma ingênua (1-K)P- neste caso", 0
t_zx: db "z=x não move a estimativa", 0
t_p0: db "P=0 e q=0: K=0, ignora a medida", 0
t_rgrande: db "r enorme: K quase 0", 0
t_qgrande: db "q enorme: K quase 1", 0
t_semqK: db "sem q, 10 medidas r=1: K=1/11", 0
t_semqP: db "sem q, 10 medidas r=1: P=1/11", 0
t_semqmono: db "sem q: P decresce monotonicamente", 0
t_seqx: db "sequência fixa: x final", 0
t_seqP: db "sequência fixa: P final", 0
t_seqK: db "sequência fixa: K final", 0
t_phi: db "Riccati q=r=1: P- = razão áurea", 0
t_phik: db "Riccati q=r=1: K = 0.6180339887", 0
t_phip: db "Riccati q=r=1: P = K", 0
t_ricpp: db "Riccati q=0.01 r=1: P-", 0
t_rick: db "Riccati q=0.01 r=1: K", 0
t_ricp: db "Riccati q=0.01 r=1: P = K (r=1)", 0
t_rick2: db "Riccati q=0.1 r=0.25: K", 0
t_riciter: db "Riccati: iteração converge a forma fechada", 0
t_ricmono_q: db "Riccati: q maior => K maior", 0
t_ricmono_r: db "Riccati: r maior => K menor", 0
t_cv1k0: db "CV 1 passo: K0=2/3", 0
t_cv1k1: db "CV 1 passo: K1=1/3", 0
t_cv1p: db "CV 1 passo: posição=4/3", 0
t_cv1v: db "CV 1 passo: velocidade=2/3", 0
t_cv1p00: db "CV 1 passo: P00=2/3 (Joseph)", 0
t_cv1p01: db "CV 1 passo: P01=1/3", 0
t_cv1p11: db "CV 1 passo: P11=2/3", 0
t_cv1sim: db "CV 1 passo: P simétrica", 0
t_cv1det: db "CV 1 passo: det(P)=1/3", 0
t_cv1tr: db "CV 1 passo: traço de P diminui", 0
t_cvrb: db "CV 60/369: RMSE das medidas", 0
t_cvrf: db "CV 60/369: RMSE filtrado", 0
t_cvrs: db "CV 60/369: RMSE suavizado RTS", 0
t_cvfilt: db "CV: filtrado melhor que medidas cruas", 0
t_cvsuav: db "CV: suavizado melhor que filtrado", 0
t_cvnis: db "CV: NIS médio", 0
t_cvnisfaixa: db "CV: NIS médio entre 0.5 e 1.5", 0
t_cvinov: db "CV: inovação média", 0
t_cvv: db "CV: velocidade final", 0
t_cvp: db "CV: posição final", 0
t_cvk0: db "CV: K0 final (regime)", 0
t_cvk1: db "CV: K1 final (regime)", 0
t_cvp00: db "CV: P00 final", 0
t_cvp11: db "CV: P11 final", 0
t_cvsim: db "CV: P final simétrica", 0
t_cvdet: db "CV: det(P) final positivo", 0
t_ps00: db "RTS: P00 suavizada no início", 0
t_pf00: db "RTS: P00 filtrada no início", 0
t_psmenor: db "RTS: suavizar reduz a variância inicial", 0
t_psfim: db "RTS: último ponto suavizado = filtrado", 0
t_vs0: db "RTS: velocidade inicial suavizada", 0
t_vs0perto: db "RTS: v inicial suavizada mais perto de 1.5", 0
t_kregime: db "CV: K0 estabiliza (passo 30 vs 60)", 0
t_simx: db "simula 200/42: x final", 0
t_simp: db "simula 200/42: P final", 0
t_simk: db "simula 200/42: K final", 0
t_simrb: db "simula: RMSE das medidas", 0
t_simrf: db "simula: RMSE filtrado", 0
t_simnis: db "simula: NIS médio", 0
t_siminov: db "simula: inovação média", 0
t_simfilt: db "simula: filtrado muito melhor que cru", 0

section .text
%macro CKC 4
    lea rdi, [%1]
    movsd xmm0, [%2]
    movsd xmm1, [%3]
    movsd xmm2, [%4]
    call check_close
%endmacro
%macro CKLT 3
    lea rdi, [%1]
    movsd xmm0, [%2]
    movsd xmm1, [%3]
    call check_lt
%endmacro

cmd_test:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    mov qword [test_total], 0
    mov qword [test_fails], 0
    ; --- LCG
    mov edi, 369
    call rng_seed
    call rng_uniform
    movsd [tmp_a], xmm0
    CKC t_u1, tmp_a, e_u1, tol_1e6
    call rng_uniform
    movsd [tmp_a], xmm0
    CKC t_u2, tmp_a, e_u2, tol_1e6
    call rng_uniform
    movsd [tmp_a], xmm0
    CKC t_u3, tmp_a, e_u3, tol_1e6
    mov edi, 369
    call rng_seed
    call rng_uniform
    movsd xmm1, [e_u1]
    comisd xmm0, xmm1
    sete al
    ; igualdade exata pode falhar por arredondamento do literal: usa tolerância
    subsd xmm0, xmm1
    andpd xmm0, [absmask]
    comisd xmm0, [tol_1e9]
    setbe al
    movzx esi, al
    lea rdi, [t_udet]
    call check_true
    mov edi, 369
    call rng_seed
    call rng_gauss
    movsd [tmp_a], xmm0
    CKC t_g1, tmp_a, e_g1, tol_1e6
    ; média/variância/faixa da gaussiana
    mov edi, 7
    call rng_seed
    xorps xmm0, xmm0
    movsd [tmp_a], xmm0        ; soma
    movsd [tmp_b], xmm0        ; soma de quadrados
    mov ebx, 1                 ; flag de faixa
    mov r12d, 20000
.gloop:
    call rng_gauss
    movsd xmm1, [tmp_a]
    addsd xmm1, xmm0
    movsd [tmp_a], xmm1
    movsd xmm1, xmm0
    mulsd xmm1, xmm0
    addsd xmm1, [tmp_b]
    movsd [tmp_b], xmm1
    comisd xmm0, [c_m6]
    jb .gfora
    comisd xmm0, [c_6]
    jbe .gok
.gfora:
    xor ebx, ebx
.gok:
    dec r12d
    jnz .gloop
    movsd xmm0, [tmp_a]
    divsd xmm0, [c_20000]
    movsd [tmp_c], xmm0
    CKC t_gmedia, tmp_c, e_gmedia, tol_1e3
    movsd xmm0, [tmp_b]
    divsd xmm0, [c_20000]
    movsd xmm1, [tmp_c]
    mulsd xmm1, xmm1
    subsd xmm0, xmm1
    movsd [tmp_c], xmm0
    CKC t_gvar, tmp_c, e_gvar, tol_1e3
    lea rdi, [t_gfaixa]
    mov esi, ebx
    call check_true
    ; --- passo A
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd [k_r], xmm0
    movsd xmm0, [c_2]
    movsd [k_z], xmm0
    call passo1d
    CKC t_pK, k_K, c_0p5, tol_1e9
    CKC t_px, k_x, c_1, tol_1e9
    CKC t_pP, k_P, c_0p5, tol_1e9
    CKC t_py, k_y, c_2, tol_1e9
    CKC t_pS, k_S, c_2, tol_1e9
    CKC t_pnis, k_nis, c_2, tol_1e9
    movsd xmm0, [c_1]
    subsd xmm0, [k_K]
    mulsd xmm0, [k_Pprior]
    movsd [tmp_a], xmm0
    CKC t_joseph, k_P, tmp_a, tol_1e9
    ; z = x
    mov rax, 0x4008000000000000   ; 3.0
    mov [k_x], rax
    mov [k_z], rax
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd [k_r], xmm0
    xorps xmm0, xmm0
    movsd [k_q], xmm0
    call passo1d
    CKC t_zx, k_x, c_3, tol_1e9
    ; P=0, q=0
    xorps xmm0, xmm0
    movsd [k_P], xmm0
    movsd xmm0, [c_10]
    movsd [k_z], xmm0
    call passo1d
    CKC t_p0, k_x, c_3, tol_1e9
    ; r enorme
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd xmm0, [c_1e6]
    movsd [k_r], xmm0
    movsd xmm0, [c_10]
    movsd [k_z], xmm0
    call passo1d
    CKLT t_rgrande, k_K, c_0p001
    ; q enorme
    movsd xmm0, [c_1e6]
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [k_r], xmm0
    movsd xmm0, [c_5]
    movsd [k_z], xmm0
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    call passo1d
    CKLT t_qgrande, c_0p999, k_K
    ; --- sem q: K e P -> 1/(n+1)
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd [k_r], xmm0
    movsd [k_z], xmm0
    movsd [tmp_a], xmm0        ; P anterior
    mov ebx, 1                 ; flag monotônica
    mov r12d, 10
.semq:
    call passo1d
    movsd xmm0, [k_P]
    comisd xmm0, [tmp_a]
    jb .semq_ok
    xor ebx, ebx
.semq_ok:
    movsd xmm0, [k_P]
    movsd [tmp_a], xmm0
    dec r12d
    jnz .semq
    CKC t_semqK, k_K, e_1_11, tol_1e9
    CKC t_semqP, k_P, e_1_11, tol_1e9
    lea rdi, [t_semqmono]
    mov esi, ebx
    call check_true
    ; --- sequência fixa (sem imprimir)
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd xmm0, [c_1]
    movsd [k_P], xmm0
    movsd xmm0, [tol_1e2]
    movsd [k_q], xmm0
    movsd xmm0, [c_0p25]
    movsd [k_r], xmm0
    xor ebx, ebx
.seq:
    cmp rbx, N_ZS
    jae .seq_fim
    lea rax, [zs_fixas]
    movsd xmm0, [rax+rbx*8]
    movsd [k_z], xmm0
    call passo1d
    inc rbx
    jmp .seq
.seq_fim:
    CKC t_seqx, k_x, e_seq_x, tol_1e6
    CKC t_seqP, k_P, e_seq_P, tol_1e6
    CKC t_seqK, k_K, e_seq_K, tol_1e6
    ; --- Riccati
    movsd xmm0, [c_1]
    movsd [r_q], xmm0
    movsd [r_r], xmm0
    call riccati_calc
    CKC t_phi, r_Pprior, e_phi, tol_1e9
    CKC t_phik, r_K, e_phi_inv, tol_1e9
    CKC t_phip, r_Ppost, r_K, tol_1e9
    movsd xmm0, [tol_1e2]
    movsd [r_q], xmm0
    movsd xmm0, [c_1]
    movsd [r_r], xmm0
    call riccati_calc
    CKC t_ricpp, r_Pprior, e_ric_Pp, tol_1e9
    CKC t_rick, r_K, e_ric_K, tol_1e9
    CKC t_ricp, r_Ppost, r_K, tol_1e9
    movsd xmm0, [r_K]
    movsd [tmp_a], xmm0        ; K(q=0.01,r=1)
    movsd xmm0, [c_0p5]
    divsd xmm0, [c_5]          ; 0.1
    movsd [r_q], xmm0
    movsd xmm0, [c_0p25]
    movsd [r_r], xmm0
    call riccati_calc
    CKC t_rick2, r_K, e_ric_K2, tol_1e9
    CKLT t_ricmono_q, tmp_a, r_K
    movsd xmm0, [tol_1e2]
    movsd [r_q], xmm0
    movsd xmm0, [c_4]
    movsd [r_r], xmm0
    call riccati_calc
    CKLT t_ricmono_r, r_K, tmp_a
    ; iteração vs forma fechada (q=0.01, r=1)
    movsd xmm0, [tol_1e2]
    movsd [r_q], xmm0
    movsd [k_q], xmm0
    movsd xmm0, [c_1]
    movsd [r_r], xmm0
    movsd [k_r], xmm0
    call riccati_calc
    xorps xmm0, xmm0
    movsd [k_x], xmm0
    movsd [k_z], xmm0
    movsd xmm0, [c_10]
    movsd [k_P], xmm0
    mov r12d, 2000
.riciter:
    call passo1d
    dec r12d
    jnz .riciter
    CKC t_riciter, k_P, r_Ppost, tol_1e6
    ; --- CV um passo
    xorps xmm0, xmm0
    movsd [cv_p], xmm0
    movsd [cv_v], xmm0
    movsd [cv_P01], xmm0
    movsd [cv_P10], xmm0
    movsd [cv_q], xmm0
    movsd xmm0, [c_1]
    movsd [cv_P00], xmm0
    movsd [cv_P11], xmm0
    movsd [cv_dt], xmm0
    movsd [cv_r], xmm0
    movsd xmm0, [c_2]
    movsd [cv_z], xmm0
    call passo_cv
    CKC t_cv1k0, cv_K0, e_2_3, tol_1e9
    CKC t_cv1k1, cv_K1, e_1_3, tol_1e9
    CKC t_cv1p, cv_p, e_4_3, tol_1e9
    CKC t_cv1v, cv_v, e_2_3, tol_1e9
    CKC t_cv1p00, cv_P00, e_2_3, tol_1e9
    CKC t_cv1p01, cv_P01, e_1_3, tol_1e9
    CKC t_cv1p11, cv_P11, e_2_3, tol_1e9
    CKC t_cv1sim, cv_P01, cv_P10, tol_1e9
    movsd xmm0, [cv_P00]
    mulsd xmm0, [cv_P11]
    movsd xmm1, [cv_P01]
    mulsd xmm1, [cv_P10]
    subsd xmm0, xmm1
    movsd [tmp_a], xmm0
    CKC t_cv1det, tmp_a, e_1_3, tol_1e9
    movsd xmm0, [cv_P00]
    addsd xmm0, [cv_P11]
    movsd [tmp_a], xmm0
    movsd xmm0, [cv_Pp00]
    addsd xmm0, [cv_Pp11]
    movsd [tmp_b], xmm0
    CKLT t_cv1tr, tmp_a, tmp_b
    ; --- cenário CV completo
    mov qword [sim_n], 60
    mov qword [sim_seed], 369
    call run_cv
    CKC t_cvrb, st_rmse_bruto, e_cv_rmse_b, tol_1e6
    CKC t_cvrf, st_rmse_filt, e_cv_rmse_f, tol_1e6
    CKC t_cvrs, st_rmse_suav, e_cv_rmse_s, tol_1e6
    CKLT t_cvfilt, st_rmse_filt, st_rmse_bruto
    CKLT t_cvsuav, st_rmse_suav, st_rmse_filt
    CKC t_cvnis, st_nis_medio, e_cv_nis, tol_1e6
    movsd xmm0, [st_nis_medio]
    comisd xmm0, [c_0p5]
    seta al
    comisd xmm0, [c_1p5]
    setb ah
    and al, ah
    movzx esi, al
    lea rdi, [t_cvnisfaixa]
    call check_true
    CKC t_cvinov, st_inov_media, e_cv_inov, tol_1e6
    CKC t_cvv, cv_v, e_cv_v, tol_1e6
    CKC t_cvp, cv_p, e_cv_p, tol_1e6
    CKC t_cvk0, cv_K0, e_cv_K0, tol_1e6
    CKC t_cvk1, cv_K1, e_cv_K1, tol_1e6
    CKC t_cvp00, cv_P00, e_cv_P00, tol_1e6
    CKC t_cvp11, cv_P11, e_cv_P11, tol_1e6
    CKC t_cvsim, cv_P01, cv_P10, tol_1e9
    movsd xmm0, [cv_P00]
    mulsd xmm0, [cv_P11]
    movsd xmm1, [cv_P01]
    mulsd xmm1, [cv_P10]
    subsd xmm0, xmm1
    movsd [tmp_a], xmm0
    CKC t_cvdet, tmp_a, e_cv_det, tol_1e6
    lea rax, [h_Ps00]
    movsd xmm0, [rax]
    movsd [tmp_a], xmm0
    lea rax, [h_P00]
    movsd xmm0, [rax]
    movsd [tmp_b], xmm0
    CKC t_ps00, tmp_a, e_ps00, tol_1e6
    CKC t_pf00, tmp_b, e_pf00, tol_1e6
    CKLT t_psmenor, tmp_a, tmp_b
    lea rax, [h_ps]
    movsd xmm0, [rax+59*8]
    movsd [tmp_a], xmm0
    lea rax, [h_p]
    movsd xmm0, [rax+59*8]
    movsd [tmp_b], xmm0
    CKC t_psfim, tmp_a, tmp_b, tol_1e9
    lea rax, [h_vs]
    movsd xmm0, [rax]
    movsd [tmp_a], xmm0
    CKC t_vs0, tmp_a, e_vs0, tol_1e6
    movsd xmm0, [tmp_a]
    subsd xmm0, [c_1p5]
    andpd xmm0, [absmask]
    movsd [tmp_a], xmm0
    lea rax, [h_v]
    movsd xmm0, [rax]
    subsd xmm0, [c_1p5]
    andpd xmm0, [absmask]
    movsd [tmp_b], xmm0
    CKLT t_vs0perto, tmp_a, tmp_b
    ; K0 no passo 30 (índice 29) vs final
    lea rax, [h_Pp00]
    movsd xmm0, [rax+29*8]
    movsd xmm1, xmm0
    addsd xmm1, [c_r_cv]
    divsd xmm0, xmm1
    subsd xmm0, [cv_K0]
    andpd xmm0, [absmask]
    movsd [tmp_a], xmm0
    CKLT t_kregime, tmp_a, c_1e_5
    ; --- simulação 1D
    mov qword [sim_n], 200
    mov qword [sim_seed], 42
    call run_simula1d
    CKC t_simx, k_x, e_sim_x, tol_1e6
    CKC t_simp, k_P, e_sim_P, tol_1e6
    CKC t_simk, k_K, e_sim_K, tol_1e6
    CKC t_simrb, st1_rmse_bruto, e_sim_rb, tol_1e6
    CKC t_simrf, st1_rmse_filt, e_sim_rf, tol_1e6
    CKC t_simnis, st1_nis_medio, e_sim_nis, tol_1e6
    CKC t_siminov, st1_inov_media, e_sim_inov, tol_1e6
    CKLT t_simfilt, st1_rmse_filt, st1_rmse_bruto
    ; --- resumo
    lea rdi, [fmt_testes]
    mov rsi, [test_total]
    sub rsi, [test_fails]
    mov rdx, [test_total]
    xor eax, eax
    call printf wrt ..plt
    xor eax, eax
    cmp qword [test_fails], 0
    je .fim
    mov eax, 1
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

; ---------------------------------------------------------------- main
main:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    movsxd rax, edi
    mov [g_argc], rax
    mov [g_argv], rsi
    cmp rax, 2
    jb .ajuda
    mov rbx, [rsi+8]           ; argv[1]
    mov rdi, rbx
    lea rsi, [nome_version1]
    call strcmp wrt ..plt
    test eax, eax
    jz .version
    mov rdi, rbx
    lea rsi, [nome_version2]
    call strcmp wrt ..plt
    test eax, eax
    jz .version
    mov rdi, rbx
    lea rsi, [nome_ajuda1]
    call strcmp wrt ..plt
    test eax, eax
    jz .ajuda
    mov rdi, rbx
    lea rsi, [nome_ajuda2]
    call strcmp wrt ..plt
    test eax, eax
    jz .ajuda
    mov rdi, rbx
    lea rsi, [nome_ajuda3]
    call strcmp wrt ..plt
    test eax, eax
    jz .ajuda
    mov rdi, rbx
    lea rsi, [nome_demo]
    call strcmp wrt ..plt
    test eax, eax
    jz .demo
    mov rdi, rbx
    lea rsi, [nome_test1]
    call strcmp wrt ..plt
    test eax, eax
    jz .test
    mov rdi, rbx
    lea rsi, [nome_test2]
    call strcmp wrt ..plt
    test eax, eax
    jz .test
    mov rdi, rbx
    lea rsi, [nome_grafico]
    call strcmp wrt ..plt
    test eax, eax
    jz .grafico
    mov rdi, rbx
    lea rsi, [nome_passo]
    call strcmp wrt ..plt
    test eax, eax
    jz .passo
    mov rdi, rbx
    lea rsi, [nome_sequencia]
    call strcmp wrt ..plt
    test eax, eax
    jz .sequencia
    mov rdi, rbx
    lea rsi, [nome_riccati]
    call strcmp wrt ..plt
    test eax, eax
    jz .riccati
    mov rdi, rbx
    lea rsi, [nome_simula]
    call strcmp wrt ..plt
    test eax, eax
    jz .simula
    mov rdi, rbx
    lea rsi, [nome_cv]
    call strcmp wrt ..plt
    test eax, eax
    jz .cv
    mov rdi, rbx
    lea rsi, [nome_suaviza]
    call strcmp wrt ..plt
    test eax, eax
    jz .suaviza
    mov rdi, rbx
    lea rsi, [nome_json]
    call strcmp wrt ..plt
    test eax, eax
    jz .json
    mov rdi, rbx
    lea rsi, [nome_pagina]
    call strcmp wrt ..plt
    test eax, eax
    jz .pagina
    lea rdi, [str_erro_uso]
    call puts wrt ..plt
    mov eax, 2
    jmp .fim
.version:
    lea rdi, [str_version]
    call puts wrt ..plt
    xor eax, eax
    jmp .fim
.ajuda:
    call cmd_ajuda
    jmp .fim
.demo:
    call cmd_demo
    jmp .fim
.test:
    call cmd_test
    jmp .fim
.grafico:
    call cmd_grafico
    jmp .fim
.passo:
    call cmd_passo
    jmp .fim
.sequencia:
    call cmd_sequencia
    jmp .fim
.riccati:
    call cmd_riccati
    jmp .fim
.simula:
    call cmd_simula
    jmp .fim
.cv:
    call cmd_cv
    jmp .fim
.suaviza:
    call cmd_suaviza
    jmp .fim
.json:
    call cmd_json
    jmp .fim
.pagina:
    call cmd_pagina
.fim:
    pop r12
    pop rbx
    pop rbp
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
