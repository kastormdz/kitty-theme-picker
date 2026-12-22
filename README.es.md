# kitty-theme-picker

<p align="center">
  <img src="kitty-theme-picker.png" alt="kitty-theme-picker en acción" width="800">
</p>

[English](README.md) | Español

Selector interactivo de temas para Kitty, con vista previa en vivo.

## Qué hace

Es un solo script en Bash. Toma los esquemas de color que ya tenés en disco, los pone en una lista de `fzf` y le aplica el que esté bajo el cursor a la terminal desde la que lo lanzaste, a través del protocolo de control remoto de Kitty. Movés el cursor y la ventana se repinta. Sin ventanas auxiliares, sin un demonio dando vueltas.

Si apretás Enter, la elección se escribe en `current-theme.conf`. Si apretás Esc, los colores que tenías antes vuelven.

También se ocupa de lo suyo: chequea las dependencias al arrancar, baja las colecciones de temas cuando el catálogo local está flaco, y durante el uso normal no necesita red.

## Características

- Vista previa en vivo: cada movimiento del cursor repinta la terminal activa desde el comando de preview de fzf, así el selector no se bloquea mientras Kitty aplica los colores.
- Fidelidad completa del tema: aplica toda la paleta (`color0`–`color255`) más los colores de barra de pestañas, bordes, marcas y titlebar del archivo del tema, no solo los 16 básicos.
- Arranca con el cursor sobre el tema que estás usando ahora mismo, detectado por checksum del contenido y no por nombre de archivo.
- Bootstrap del catálogo: con menos de 400 temas locales se baja `dexpota/kitty-themes` y el oficial `kovidgoyal/kitty-themes`. Los archivos que ya tenés nunca se sobrescriben.
- Chequeo de dependencias al arranque, con errores que dicen qué binario falta: `bash >= 4`, `fzf` (0.28 o superior recomendado), `kitty`, `awk`, `sort`, `cksum`.
- Al confirmar también actualiza los colores *configured* de Kitty, los que heredan las ventanas y pestañas nuevas: el tema ya está puesto cuando abrís la siguiente.
- Cancelar es seguro: toma una instantánea de los colores por IPC antes de empezar y los devuelve con `Esc` o `Ctrl-C`.
- Caminos calientes sin forks: la lista se arma de una pasada, el tema activo se detecta con un solo `cksum` sobre el catálogo, el socket de IPC queda cacheado, el preview se aplica de forma asincrónica y la instantánea solo cubre las claves que el selector puede tocar.

## Requisitos

- Kitty con `allow_remote_control socket-only` y `listen_on unix:$XDG_RUNTIME_DIR/kitty-theme-sync` en `kitty.conf`. El socket se busca primero en el runtime dir del usuario y después en `/tmp`, así que el viejo `unix:/tmp/kitty-theme-sync` sigue andando sin tocar nada.
- `fzf` (0.28+ para la posición inicial del cursor), `awk`, `sort`, `cksum`.
- `curl` o `wget`, solo para la descarga automática del catálogo.

## Instalación rápida

Una línea que baja el script, lo instala, completa el catálogo y te dice qué falta:

```bash
curl -fsSL https://raw.githubusercontent.com/kastormdz/kitty-theme-picker/main/kitty-theme-picker.sh | bash
```

Ejecutado así, el script se da cuenta de que viene por `stdin`, se baja a sí mismo desde GitHub a `~/.local/bin/kitty-theme-picker.sh`, completa el catálogo si hace falta e informa el estado de las dependencias y de la configuración de IPC de Kitty.

## Instalación desde el repositorio

```bash
./kitty-theme-picker.sh install
```

`install` hace cinco cosas:

- Copia el script a `~/.local/bin` con el bit de ejecución. Si ya hay un symlink apuntando a este repo, lo deja como está.
- Se fija si `~/.local/bin` está en tu `PATH` y avisa si no.
- Busca las dependencias (`fzf`, `kitty`, `awk`, `sort`, `cksum`, `tar`, `curl` o `wget`) y nombra las que no encuentra.
- Completa el catálogo de temas si está por debajo del umbral, igual que en un arranque normal.
- Revisa que `kitty.conf` tenga las dos líneas de IPC que pide la vista previa y el `include current-theme.conf` que hace que el tema guardado sobreviva a un reinicio, y te dice qué agregar si falta alguna.

Es idempotente. Podés correrlo las veces que quieras; la segunda no cambia nada.

La instalación manual sigue valiendo:

```bash
mkdir -p ~/.local/bin
ln -sf "$(pwd)/kitty-theme-picker.sh" ~/.local/bin/kitty-theme-picker.sh
```

Asegurate de que `~/.local/bin` esté en tu `PATH`.

## Actualizar el catálogo

```bash
kitty-theme-picker.sh refresh
```

Vuelve a bajar las dos colecciones y suma solo los temas nuevos de upstream. Los archivos que ya tenés, incluidos los tuyos, nunca se sobrescriben. No necesita una instancia de Kitty abierta.

## Uso

Ejecutá `kitty-theme-picker` dentro de cualquier ventana de Kitty. Recorré la lista con las flechas para ver cada tema aplicado en vivo. `Enter` lo aplica y guarda la elección en `current-theme.conf`; `Esc` devuelve los colores anteriores sin guardar nada.

## Notas técnicas

El selector escribe en un solo archivo: `current-theme.conf`, en el directorio de configuración de Kitty. Cualquier otra cosa que regenere ese archivo te pisa la elección guardada.

La aplicación en vivo va por `kitty @ set-colors` sobre el socket de la ventana en la que estás (`$KITTY_LISTEN_ON`). Solo si ese no está disponible cae al socket más reciente.

El socket de control remoto se busca primero en `$XDG_RUNTIME_DIR` y después en `/tmp`. Con `allow_remote_control socket-only`, cualquier cosa que pueda conectarse a ese socket controla Kitty, así que importa dónde vive. `/tmp` es un directorio compartido y ahí la única protección es el umask con el que Kitty lo crea: `umask 0022` te deja `srwxr-xr-x`, sin permiso de escritura para nadie más, mientras que `umask 0002` daría `srwxrwxr-x` y cualquiera de tu grupo podría conectarse. El runtime dir del usuario (`/run/user/<uid>`, modo `0700`) saca el umask de la ecuación.
