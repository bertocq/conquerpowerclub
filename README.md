# Conquer Power Club

Web del club de powerlifting Conquer Power Club (Oviedo, AEP/IPF).

Es una web estática: un pequeño script en Ruby lee los datos de `data/` y genera páginas HTML en `docs/`, que es la
carpeta que publica GitHub Pages. No hace falta Node, npm ni ninguna gema: solo Ruby.

## Requisitos

- Ruby (cualquier versión reciente; probado con Ruby 4.0).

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
