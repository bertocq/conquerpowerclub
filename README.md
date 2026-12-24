# Conquer Power Club

Web del club de powerlifting Conquer Power Club (Oviedo, AEP/IPF).

Es una web estática: un pequeño script en Ruby lee los datos de `data/` y genera páginas HTML en `docs/`, que es la
carpeta que publica GitHub Pages. No hace falta Node, npm ni ninguna gema: solo Ruby.

## Requisitos

- Ruby 3.0 o superior (probado con Ruby 4.0), **o bien** Docker con [Colima](https://colima.run), sin instalar
  Ruby en tu ordenador (ver la sección siguiente).

## Usarla en local con Colima (sin instalar Ruby)

Colima es una alternativa gratuita y de código abierto a Docker Desktop para macOS: arranca una pequeña máquina
virtual con Docker dentro. Así no hace falta instalar ni gestionar versiones de Ruby: cada comando se ejecuta en un
contenedor con la imagen oficial `ruby:4.0-slim`, que se descarga sola la primera vez.

### Instalar Colima (una sola vez)

Con [Homebrew](https://brew.sh):

```bash
brew install colima docker   # Colima + el cliente de Docker (no instala Docker Desktop)
colima start                 # arranca la máquina virtual (tarda un poco la primera vez)
docker run --rm hello-world  # comprobación: debe imprimir «Hello from Docker!»
```

- `colima start` hay que ejecutarlo después de cada reinicio del ordenador. Si prefieres que arranque solo:
  `brew services start colima`.
- `colima stop` la detiene y libera memoria cuando no la uses.
- Si `docker` dice «Cannot connect to the Docker daemon», comprueba `colima status`. Si no está arrancada, ejecuta
  `colima start`. Si está arrancada, Docker apunta a otro sitio (pasa tras desinstalar Docker Desktop): ejecuta
  `docker context use colima`.

### Comandos

Desde la carpeta del repositorio, con el script `./dev`:

```bash
./dev check                          # comprobar los datos
./dev build                          # generar la web en docs/
./dev build --draft                  # vista previa con todos los atletas (tmp/preview/, nunca se publica)
BUILD_DATE=2026-01-01 ./dev build    # simular otra fecha («hoy» decide qué competiciones son próximas)
./dev shell                          # abrir una terminal dentro del contenedor
```

`./dev` comprueba que Colima esté arrancada (y, si no, dice qué hacer) y ejecuta el comando en un contenedor
`ruby:4.0-slim`. Es lo mismo que escribir, por ejemplo:

```bash
docker run --rm -i -v "$PWD":/app -w /app -e TZ=Europe/Madrid ruby:4.0-slim ruby build.rb
```

Qué hace cada parte: `--rm` borra el contenedor al terminar; `-v "$PWD":/app -w /app` le da acceso a la carpeta del
repositorio (los ficheros generados aparecen directamente en `docs/`); `-e TZ=Europe/Madrid` usa la hora de España
(los contenedores van en UTC y, cerca de medianoche, «hoy» sería el día equivocado).

## Editar contenido

Todo el contenido está en ficheros JSON dentro de `data/`:

| Fichero | Qué contiene |
|---|---|
| `site.json` | Nombre, textos generales, Instagram, WhatsApp y email (opcionales), precios de «Empieza en el powerlifting», día abierto. |
| `athletes.json` | Atletas. `listed` = aparece en la web pública; `profile` = tiene página propia (solo con consentimiento). `endYear: null` = en activo. |
| `events.json` | Competiciones. `organisedByClub: true` para las organizadas por el club (admiten crónica, fotos y cifras). |
| `results.json` | Un resultado por atleta y competición (marcas en kg, puesto, medalla). |
| `locations.json` | Gimnasios (dirección y horario). |
| `shop.json` | Diseños de la tienda (`on-sale` = a la venta, `past` = anteriores). Ahora mismo son de ejemplo. |
| `sponsors.json` | Patrocinadores y niveles de patrocinio. |

Las imágenes van en `assets/img/` y en los JSON se indican sin ese prefijo (por ejemplo `"shop/camiseta.svg"`).
Los textos fijos de cada página están en `templates/pages/` y el estilo en `assets/css/site.css`.

**Datos personales:** no pongas `"profile": true`, biografía, fotos ni Instagram de un atleta sin su consentimiento
por escrito (y el de su tutor si es menor).

## Generar la web

```bash
ruby tools/check_data.rb   # comprueba que los datos son correctos
ruby build.rb              # comprueba los datos y regenera docs/ por completo
```

Si hay un error en los datos, el script lo explica y no genera nada.

Para ver el resultado, abre `docs/index.html` con doble clic en el navegador.

## Vista previa con todos los atletas

```bash
ruby build.rb --draft
```

Genera `tmp/preview/` con todos los atletas, también los que aún no han dado su consentimiento, y una página propia
para cada uno. Lleva un aviso amarillo «Vista previa: incluye datos sin consentimiento — no publicar». Sirve para
revisar; **nunca se publica** (la carpeta `tmp/` no se sube al repositorio).

## Publicar en GitHub Pages

1. Edita los datos, ejecuta `ruby build.rb` y revisa los cambios en `docs/`.
2. Sube los cambios (incluida la carpeta `docs/`) a la rama `master`.
3. La primera vez: en GitHub, **Settings → Pages → Build and deployment → Source: Deploy from a branch**, rama
   `master`, carpeta `/docs`, y guarda.

La web queda en `https://<usuario-u-organización>.github.io/conquerpowerclub/`. Todos los enlaces son relativos, así
que funciona igual en esa dirección, con un dominio propio o abriendo los ficheros en local.
La única excepción es `404.html`, que usa enlaces absolutos a partir de `"basePath"` en `data/site.json`
(`"/conquerpowerclub/"`). Si publicas con un dominio propio en la raíz, cámbialo a `"/"`.
