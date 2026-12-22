# App de séries (Flutter)

Para conteúdo de domínio público, arquivos próprios ou APIs autorizadas.

## Levar para o GitHub e gerar o APK

Estrutura do repositório:

```
README.md
lib/main.dart
lib/download_service.dart
.github/workflows/build.yml
```

### Pelo celular (navegador)

1. Em github.com, crie um repositório novo (marque "Add a README").
2. Toque em **Add file > Create new file**.
3. No nome, escreva o caminho completo, por exemplo `lib/main.dart`, e cole o conteúdo.
4. Toque em **Commit changes**. Repita para `lib/download_service.dart` e, por último, `.github/workflows/build.yml`.
5. Abra a aba **Actions** e espere o "Gerar APK" terminar.
6. Abra a execução e baixe **series-app-apk** (um .zip com o APK dentro).

### Pelo computador

Crie um repositório vazio no GitHub, organize as pastas como acima e rode:

```bash
git init
git add .
git commit -m "Primeira versão"
git branch -M main
git remote add origin https://github.com/SEU_USUARIO/SEU_REPO.git
git push -u origin main
```

Se o build falhar, copie o erro da aba Actions e envie para correção.

## Comando FFmpeg (360p, dublado)

```bash
ffmpeg -y -i entrada.mkv \
  -map 0:v:0 -map 0:2 -map 0:1 \
  -sn -dn \
  -vf "scale=-2:min(360\,ih)" -fpsmax 24 \
  -c:v libx264 -preset veryfast -crf 28 \
  -maxrate 192k -bufsize 384k \
  -pix_fmt yuv420p -profile:v main \
  -c:a aac -b:a 64k -ac 2 -ar 44100 \
  -metadata:s:a:0 language=por -metadata:s:a:1 language=eng \
  -disposition:a:0 default -disposition:a:1 0 \
  -movflags +faststart saida.mp4
```

| Parâmetro | O que faz |
|---|---|
| `-y` | Sobrescreve a saída. |
| `-i` | Arquivo de entrada. |
| `-map 0:v:0` | Primeiro vídeo. |
| `-map 0:2` | **Áudio em português.** Aqui é o stream 2; o app descobre o número certo com FFprobe. Vai primeiro na saída. |
| `-map 0:1` | Áudio original, opcional, para alternar no player. |
| `-sn -dn` | Remove legendas e dados. |
| `scale=-2:min(360\,ih)` | Altura até 360 sem ampliar; largura par e proporcional. |
| `-fpsmax 24` | Limita a 24 quadros por segundo. |
| `-c:v libx264` | Vídeo H.264. |
| `-preset veryfast` | Mais rápido no celular, arquivo um pouco maior. |
| `-crf 28` | Qualidade constante. |
| `-maxrate` / `-bufsize` | Teto de bitrate, para o arquivo não estourar a meta. |
| `-pix_fmt yuv420p -profile:v main` | Compatibilidade com celulares. |
| `-c:a aac -b:a 64k` | Áudio AAC, adequado para voz. |
| `-ac 2 -ar 44100` | Estéreo, 44,1 kHz. |
| `-metadata:s:a:N` | Idioma de cada faixa de saída. |
| `-disposition` | A dublagem toca por padrão. |
| `-movflags +faststart` | Índice no início do arquivo. |

`-map` usa o número do stream na **entrada**. Veja os números com `ffprobe entrada.mkv`.

## Tamanhos (20 minutos)

| Modo | Áudios | Teto de vídeo | Máximo aproximado |
|---|---|---|---|
| 360p | 1 | 240k | 46 MB |
| 360p | 2 | 192k | 48 MB |
| 240p | 1 | 120k | 25 MB |
| 240p | 2 | 80k | 26 MB |

O CRF pode gerar arquivos menores que 30 MB em cenas simples.

## Limites

- O original é baixado inteiro antes de comprimir: economiza espaço, **não dados móveis**. Para economizar dados, comprima no servidor.
- O link precisa ser direto para o arquivo de vídeo.
- Android: continua em segundo plano com notificação, mas para se o app for fechado na lista de recentes. Android 15+ limita esse serviço a 6 h por dia.
- iOS: este código não garante a compressão em segundo plano; mantenha o app aberto.
- `libx264` é GPL: o app distribuído precisa seguir a GPL 3.0.
