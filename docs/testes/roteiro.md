# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.3.0 · PoC · Codificação e decodificação (#3) · fim da Fase 0

A automação já fez a matriz inteira no MacBook, decodificou cada stream no iMac pelo SSH e fez uma rodada ao vivo pelo Wi-Fi. Os números estão no `NOTES.md` e no PR. Ainda não há imagem na tela do iMac; ela chega na Fase 1. Não há nada para olhar.

Fica uma decisão sua, que fecha a Fase 0.

1. **A configuração da Fase 1.** Leia o resumo no PR ou em "Configuração escolhida para a Fase 1", no `NOTES.md`:
   - HEVC pelo codificador comum do M2;
   - uma faixa só de 4096×2304;
   - 25 Mbps de início;
   - receptor em NV12.

   Diga se aprova, ou o que quer mudar.
2. **O que continua em aberto, sem bloquear a Fase 1:** as medições sem `awdl0` e por cabo (#6), quando você quiser.
