# Apache-WebServer

Proyecto sencillo y listo para producción básica que permite instalar, configurar e iniciar automáticamente un servidor web HTTP con **Apache2** en cualquier distribución Linux basada en **Debian** o **Ubuntu**, escuchando en `0.0.0.0:80` y sirviendo una página minimalista configurable.

## Características

- **Apache2 HTTP puro**: escucha en el puerto TCP `80` sobre todas las interfaces (`0.0.0.0:80`), sin HTTPS ni certificados SSL.
- **Acceso abierto**: configurado con `Require all granted` para aceptar conexiones desde cualquier dirección IP (sujeto a red y firewall).
- **Instalación automatizada e idempotente**: `install.sh` puede ejecutarse múltiples veces sin duplicar configuraciones ni generar errores.
- **Detección de conflictos**: si el puerto `80` ya está ocupado por otro proceso distinto de Apache2, informa exactamente qué proceso lo utiliza.
- **Página minimalista configurable**: fondo blanco, texto negro grande y centrado; muestra `"Servidor 1"` por defecto y se puede cambiar fácilmente a `"Servidor 2"`, `"Servidor 3"`, etc.
- **Verificación rápida**: `status.sh` muestra el estado del servicio, puerto de escucha, direcciones IP de la máquina y prueba HTTP local con `curl`.

## Estructura del proyecto

```text
Apache-WebServer/
├── install.sh
├── status.sh
├── index.html
├── README.md
└── .gitignore
```

## Requisitos

- Sistema operativo Linux basado en **Debian** o **Ubuntu**.
- Permisos de administrador (`root` o `sudo`).
- Puerto TCP `80` libre (o ya utilizado por `apache2`).
- Conexión a internet para instalar paquetes con `apt-get` si Apache2 aún no está instalado.

## Procedimiento de instalación y uso

1. **Clonar el repositorio:**

```bash
git clone URL_DEL_REPOSITORIO
```

2. **Entrar al directorio del proyecto:**

```bash
cd Apache-WebServer
```

3. **Dar permisos de ejecución a los scripts:**

```bash
chmod +x install.sh status.sh
```

4. **Instalar y levantar el servidor web:**

```bash
sudo ./install.sh
```

5. **Consultar el estado del servidor:**

```bash
./status.sh
```

6. **Acceder desde un navegador:**

Abre cualquiera de las direcciones IP mostradas por `install.sh` o `status.sh`:

```text
http://IP_DEL_SERVIDOR
```

## Personalizar el texto mostrado (`Servidor 1`, `Servidor 2`, etc.)

Por defecto la página muestra **`Servidor 1`**. Puedes cambiarlo fácilmente de cualquiera de estas formas:

- **Opción 1: Pasar el texto como argumento al instalar**

```bash
sudo ./install.sh "Servidor 2"
```

- **Opción 2: Usar la variable de entorno `SERVER_NAME`**

```bash
sudo SERVER_NAME="Servidor 3" ./install.sh
```

- **Opción 3: Editar la variable `DEFAULT_SERVER_NAME` en `install.sh`**

Modifica la línea `DEFAULT_SERVER_NAME="Servidor 1"` al inicio de `install.sh` y vuelve a ejecutar `sudo ./install.sh`.

- **Opción 4: Editar directamente `index.html`**

Cambia el texto dentro de `<title>` y `<h1 id="server-name">` en `index.html` y ejecuta `sudo ./install.sh`.

## Solución de problemas

- **El puerto 80 está ocupado:** si otro servicio (por ejemplo `nginx`) usa el puerto 80, `install.sh` mostrará el proceso responsable. Detén o deshabilita ese servicio antes de reintentar.
- **No se puede acceder desde otra máquina:** verifica las reglas de firewall locales (por ejemplo `sudo ufw allow 80/tcp` si UFW está activo) y las reglas de seguridad de tu red o proveedor en la nube.
