import Foundation

enum HelpBlock {
    case paragraph(String)
    case heading(String)
    case steps([String])
    case tip(String)
    case warning(String)
    case shortcuts([(keys: String, action: String)])
    case list([String])
    case link(title: String, url: URL, symbol: String)

    var plainText: String {
        switch self {
        case .paragraph(let s), .heading(let s), .tip(let s), .warning(let s): return s
        case .steps(let a), .list(let a): return a.joined(separator: " ")
        case .shortcuts(let a): return a.map { $0.keys + " " + $0.action }.joined(separator: " ")
        case .link(let title, _, _): return title
        }
    }
}

struct HelpArticle: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let blocks: [HelpBlock]

    var searchableText: String {
        (NSLocalizedString(title, comment: "") + " " + blocks.map { NSLocalizedString($0.plainText, comment: "") }.joined(separator: " "))
    }
}

enum HelpContent {
    static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    static var articles: [HelpArticle] {
        all.filter {
            (FeatureFlags.proTools || !proOnly.contains($0.id)) &&
            (FeatureFlags.workflowTools || !workflowOnly.contains($0.id)) &&
            (FeatureFlags.deployTools || !deployOnly.contains($0.id)) &&
            (FeatureFlags.integrationTools || !integrationOnly.contains($0.id)) &&
            (FeatureFlags.shortcutTools || !shortcutOnly.contains($0.id)) &&
            (FeatureFlags.orbitaPromo || $0.id != "orbita")
        }
    }

    private static let proOnly: Set<String> = ["backup", "monitor"]
    private static let workflowOnly: Set<String> = ["watch", "workflow"]
    private static let deployOnly: Set<String> = ["deploy"]
    private static let integrationOnly: Set<String> = ["cloud"]
    private static let shortcutOnly: Set<String> = ["shortcuts"]

    private static let all: [HelpArticle] = [
        HelpArticle(id: "start", title: "Primeros pasos", symbol: "flag", blocks: [
            .paragraph("ZarpaFTP muestra tu Mac a la izquierda y el servidor a la derecha. Transferir es arrastrar archivos de un lado al otro."),
            .steps([
                "Escribe el **servidor**, tu **usuario** y tu **contraseña** en la barra superior.",
                "Deja el protocolo en **Automático** y pulsa **Conectar**.",
                "Cuando se abra el panel derecho, arrastra archivos entre los paneles, o usa los botones **Subir** y **Descargar**.",
                "Sigue el progreso en el panel **Transferencias**, abajo."
            ]),
            .tip("Si solo vas a conectarte una vez, no hace falta guardar nada. Para servidores que usas a menudo, guárdalos en el gestor de sitios."),
            .paragraph("La primera vez, macOS te pedirá permiso para ver tus carpetas. Es normal: es la protección del sandbox de la App Store.")
        ]),
        HelpArticle(id: "connect", title: "Conectar a un servidor", symbol: "bolt.horizontal", blocks: [
            .heading("Modo Automático"),
            .paragraph("ZarpaFTP prueba en este orden y se queda con la primera que funcione:"),
            .list(["**SFTP** por el puerto 22", "**FTPS explícito** por el puerto 21", "**FTPS implícito** por el puerto 990", "**FTP** sin cifrar por el puerto 21"]),
            .paragraph("Si el servidor responde pero rechaza tu usuario o contraseña, ZarpaFTP se detiene y te lo dice, en lugar de seguir probando."),
            .warning("Si se conecta por FTP sin cifrar, verás un aviso naranja en la barra de estado: tu usuario y contraseña viajan en claro por la red."),
            .heading("Elegir el protocolo a mano"),
            .paragraph("Si sabes cuál usa tu servidor, selecciónalo en la lista. Los hostings compartidos suelen ofrecer solo FTP o FTPS por el puerto 21; los servidores propios o VPS suelen ofrecer SFTP por el 22."),
            .heading("Claves SSH"),
            .paragraph("En un sitio SFTP puedes elegir **Clave privada** en lugar de contraseña. Se admiten claves OpenSSH **ed25519** y **RSA**, con o sin frase de paso. La frase de paso se guarda en el Llavero."),
            .heading("Gestor de sitios"),
            .paragraph("Abre el gestor con **⌘K**. Allí puedes crear, duplicar y borrar sitios. Las contraseñas se guardan en el Llavero de macOS, nunca en un archivo."),
            .tip("Si dejas desmarcada «Guardar contraseña en el Llavero», ZarpaFTP te la pedirá en cada conexión.")
        ]),
        HelpArticle(id: "files", title: "Archivos y paneles", symbol: "rectangle.split.2x1", blocks: [
            .paragraph("Cada panel tiene botones de atrás, adelante, carpeta superior y actualizar; una barra de ruta editable, un filtro y un interruptor para mostrar archivos ocultos."),
            .list([
                "**Doble clic** en una carpeta la abre. En un archivo, lo sube o lo descarga según el panel.",
                "**Clic en la cabecera** de una columna ordena la lista.",
                "**Clic derecho** abre el menú: vista previa, editar, permisos, renombrar, nueva carpeta, copiar ruta, mostrar en Finder y eliminar.",
                "**Arrastra** archivos entre paneles, o desde Finder al panel del servidor."
            ]),
            .heading("Marcadores de ruta"),
            .paragraph("Pulsa la estrella de la cabecera de un panel para guardar la carpeta actual como marcador. Los marcadores del servidor son propios de cada servidor, y los del Mac son comunes."),
            .heading("Vista previa"),
            .paragraph("Selecciona un archivo y pulsa la **barra espaciadora**. Se muestra con Quick Look: imágenes, PDF, vídeo, texto y más. Los archivos del servidor se descargan antes (hasta 200 MB)."),
            .heading("Permisos del servidor"),
            .paragraph("Con clic derecho en un archivo o carpeta del servidor, elige **Permisos…** para marcar lectura, escritura y ejecución, o escribir el valor octal (por ejemplo 755). Funciona por SFTP y por FTP si el servidor admite SITE CHMOD."),
            .heading("Borrar"),
            .paragraph("En tu Mac, los archivos van a la **Papelera** y se pueden recuperar. En el servidor, el borrado es **definitivo** y recursivo para carpetas, por eso se pide confirmación (puedes desactivarla en Ajustes)."),
            .heading("Permisos de carpetas del Mac"),
            .paragraph("Si al abrir una carpeta ves «ZarpaFTP necesita tu permiso», pulsa **Conceder acceso** y elígela. Queda recordado. Puedes revisar y quitar accesos en Ajustes > General.")
        ]),
        HelpArticle(id: "edit", title: "Editar archivos del servidor", symbol: "square.and.pencil", blocks: [
            .paragraph("Puedes abrir un archivo del servidor en tu editor favorito y que los cambios se suban solos cada vez que guardes."),
            .steps([
                "Haz clic derecho en el archivo del servidor y elige **Editar** (o **Editar con…** para escoger la aplicación).",
                "ZarpaFTP lo descarga y lo abre. Edita y guarda como siempre.",
                "En cuanto guardas, ZarpaFTP sube el archivo. Verás «Sincronizado» en el panel de transferencias.",
                "Cuando acabes, pulsa **Terminar**: sube lo último y borra la copia local."
            ]),
            .tip("El límite para editar es de 50 MB por archivo. Para archivos más grandes, descárgalos."),
            .warning("Si el servidor cambia el archivo mientras lo editas, tu versión lo sustituirá al guardar.")
        ]),
        HelpArticle(id: "sync", title: "Sincronizar carpetas", symbol: "arrow.triangle.2.circlepath", blocks: [
            .paragraph("Compara la carpeta abierta en tu Mac con la abierta en el servidor y transfiere solo lo que ha cambiado."),
            .steps([
                "Abre en cada panel las dos carpetas que quieres sincronizar.",
                "Pulsa **Sincronizar** en la barra, o **⌥⌘S**.",
                "Elige la dirección: del Mac al servidor, del servidor al Mac, o en ambos sentidos.",
                "Revisa la lista, desmarca lo que no quieras y pulsa **Sincronizar**."
            ]),
            .list([
                "**En ambos sentidos** copia lo que falta en cada lado y, si un archivo es distinto, gana el más reciente. No borra nada.",
                "**Eliminar lo que sobra** es opcional y siempre pide confirmación. Lo del Mac va a la Papelera.",
                "**Comparar solo por tamaño** es útil con servidores que no guardan bien las fechas."
            ]),
            .tip("Las copias se hacen con la cola de transferencias, así que puedes pausarlas, cancelarlas y reintentarlas.")
        ]),
        HelpArticle(id: "transfers", title: "Transferencias", symbol: "arrow.up.arrow.down", blocks: [
            .paragraph("Todo lo que subes o descargas pasa por la cola. Verás el progreso, la velocidad y el estado de cada archivo."),
            .list([
                "**Carpetas completas**: se recorren y se transfieren con toda su estructura.",
                "**Simultáneas**: por defecto 2, hasta 8 (Ajustes > Transferencias). Cada una usa su propia conexión.",
                "**Reintentar**: las fallidas se pueden reintentar una a una o todas a la vez.",
                "**Cancelar**: una transferencia, o todas."
            ]),
            .heading("Límite de velocidad"),
            .paragraph("En Ajustes > Transferencias puedes limitar la subida y la bajada en KB/s para no saturar tu conexión. El límite se reparte entre las transferencias simultáneas."),
            .heading("Si cierras la app a medias"),
            .paragraph("Las transferencias sin terminar se guardan. La próxima vez que te conectes a ese servidor, ZarpaFTP te ofrecerá **Reanudar** desde donde se quedaron."),
            .heading("Si el archivo ya existe"),
            .paragraph("Puedes elegir qué hacer siempre en Ajustes, o que ZarpaFTP pregunte:"),
            .list(["**Sobrescribir** el archivo del destino", "**Omitir** el archivo", "**Reanudar** desde donde se quedó, si el destino es más pequeño", "**Renombrar** el nuevo, por ejemplo «informe (2).pdf»"]),
            .paragraph("Mientras hay transferencias activas, el Mac no se duerme y el icono del Dock muestra cuántas quedan.")
        ]),
        HelpArticle(id: "security", title: "Seguridad y privacidad", symbol: "lock.shield", blocks: [
            .heading("Claves de servidor SFTP"),
            .paragraph("La primera vez que conectas por SFTP, ZarpaFTP te muestra la **huella** de la clave del servidor. Confía solo si coincide con la que te dio el administrador. Si más adelante cambia, se te avisará con un mensaje en rojo: puede ser una reinstalación del servidor, o alguien suplantándolo."),
            .heading("Contraseñas"),
            .paragraph("Se guardan en el **Llavero de macOS**. ZarpaFTP nunca las escribe en archivos ni las envía a ningún sitio salvo al servidor al que te conectas."),
            .heading("Certificados FTPS"),
            .paragraph("Por defecto se verifica el certificado del servidor. Algunos hostings usan certificados que no coinciden con el nombre del servidor; en ese caso puedes activar «Aceptar certificados no válidos» en el sitio, sabiendo que reduce la protección."),
            .heading("Tus datos"),
            .paragraph("ZarpaFTP **no recopila datos**, no tiene publicidad y no usa servicios de análisis. Toda la información (sitios, huellas, marcadores, ajustes) se queda en tu Mac.")
        ]),
        HelpArticle(id: "shortcuts", title: "Atajos de teclado", symbol: "command", blocks: [
            .shortcuts([
                ("⌘K", "Abrir el gestor de sitios"),
                ("⌥⌘D", "Desconectar"),
                ("⌘U", "Subir los archivos seleccionados"),
                ("⌘D", "Descargar los archivos seleccionados"),
                ("⌥⌘S", "Sincronizar carpetas"),
                ("⌘R", "Actualizar los dos paneles"),
                ("Espacio", "Vista previa del archivo seleccionado"),
                ("⌘N", "Nueva ventana (otra conexión)"),
                ("⌘,", "Ajustes"),
                ("⌘?", "Abrir esta ayuda"),
                ("Supr", "Eliminar la selección"),
                ("Intro", "Conectar (en la barra superior)")
            ])
        ]),
        HelpArticle(id: "backup", title: "Copias de seguridad", symbol: "externaldrive.badge.timemachine", blocks: [
            .paragraph("Guarda automáticamente en tu Mac o en iCloud Drive los archivos de tu web y, si quieres, su base de datos, con historial para volver atrás cuando haga falta."),
            .steps([
                "Abre **Herramientas > Copias de seguridad** (**⌥⌘B**) y pulsa **+**.",
                "Elige el **sitio** guardado y la **carpeta del servidor** que quieres copiar.",
                "Elige la **carpeta de destino** en tu Mac, o pulsa **iCloud Drive** para guardarla allí.",
                "Elige la **frecuencia** y cuántas copias conservar. Pulsa **Copiar ahora** para probar."
            ]),
            .paragraph("Cada copia es una instantánea completa. Los archivos que no han cambiado se reutilizan sin volver a descargarlos, así que las copias nuevas son rápidas y ocupan poco."),
            .heading("Base de datos"),
            .paragraph("Con un sitio SFTP puedes incluir la base de datos: ZarpaFTP ejecuta en el servidor un comando de volcado (por ejemplo mysqldump) y guarda el resultado junto a los archivos. Usa el menú **Plantillas** para empezar con MySQL, MariaDB o PostgreSQL. Los comandos se guardan en el Llavero de macOS."),
            .heading("Restaurar con un clic"),
            .paragraph("En el historial de la copia, pulsa **Restaurar…**, elige si quieres devolver los archivos, la base de datos o ambos, y confirma. Los archivos existentes se sobrescriben; los que creaste después de la copia no se borran."),
            .warning("Para que una copia automática pueda conectarse, el sitio debe tener la contraseña guardada en el Llavero y ya haber confiado en la clave del servidor al menos una vez."),
            .tip("Las copias programadas se hacen mientras ZarpaFTP esté abierto. Activa **Abrir ZarpaFTP al iniciar sesión** en Ajustes > Herramientas para no tener que acordarte.")
        ]),
        HelpArticle(id: "monitor", title: "Monitor de webs", symbol: "waveform.path.ecg", blocks: [
            .paragraph("Vigila tus webs desde la barra de menús: si están caídas, cuándo caduca su certificado SSL y cuándo caduca el dominio. Todo se hace en tu Mac, sin cuentas ni servicios externos."),
            .steps([
                "Abre **Herramientas > Monitor de webs** (**⌥⌘M**) y pulsa **+**.",
                "Escribe la dirección completa, por ejemplo https://ejemplo.com.",
                "Elige cada cuánto comprobarla y si quieres notificaciones."
            ]),
            .heading("Qué comprueba"),
            .list([
                "**Disponibilidad**: que la web responda correctamente y cuánto tarda. Antes de avisar de una caída, vuelve a comprobarla para evitar falsas alarmas.",
                "**Texto de la página**: opcionalmente, que aparezca una palabra concreta.",
                "**Certificado SSL**: los días que le quedan.",
                "**Dominio**: los días que faltan para su caducidad, cuando el registro del dominio ofrece ese dato."
            ]),
            .heading("Avisos"),
            .paragraph("Recibirás una notificación cuando una web deje de responder, cuando vuelva a funcionar, y cuando el certificado o el dominio estén a punto de caducar (14, 7, 3 y 1 días para SSL; 60, 30, 14 y 7 para el dominio)."),
            .tip("El icono de la barra de menús muestra un aviso si alguna web está caída o algo está por caducar. Puedes ocultarlo en Ajustes > Herramientas.")
        ]),
        HelpArticle(id: "watch", title: "Carpeta vigilada", symbol: "eye", blocks: [
            .paragraph("Sube automáticamente a tu servidor cada archivo que guardes en una carpeta de tu Mac. Es ideal para trabajar en local y ver los cambios en el servidor sin arrastrar nada."),
            .steps([
                "Abre **Flujo de trabajo > Carpetas vigiladas** (**⌥⌘W**) y pulsa **+**.",
                "Elige la carpeta de tu Mac, el sitio y la carpeta del servidor.",
                "Pulsa **Iniciar**."
            ]),
            .list([
                "Los archivos se suben cuando dejan de modificarse, así no se envían a medias.",
                "Puedes excluir carpetas y archivos (por ejemplo .git o node_modules).",
                "No se borra nada en el servidor.",
                "Solo funciona mientras ZarpaFTP esté abierto."
            ]),
            .tip("Para sitios con contraseña, guárdala en el gestor de sitios: la carpeta vigilada la lee del llavero.")
        ]),
        HelpArticle(id: "workflow", title: "Pestañas, búsqueda y conflictos", symbol: "square.on.square", blocks: [
            .heading("Pestañas"),
            .paragraph("Pulsa **⌘T** para abrir otra conexión en una pestaña nueva. Cada pestaña tiene su propio servidor y sus propias transferencias."),
            .heading("Buscar en el servidor"),
            .paragraph("Con **⌥⌘F** buscas archivos por nombre (admite * y ?) en la carpeta actual y sus subcarpetas. Con SFTP también puedes buscar texto dentro de los archivos."),
            .heading("Conflictos al editar"),
            .paragraph("Si editas un archivo del servidor y alguien lo cambia mientras tanto, ZarpaFTP no lo sobrescribe: te avisa y te deja **ver las diferencias**, **sobrescribir** con tu versión o **usar la del servidor**."),
            .heading("Horario de límites"),
            .paragraph("En Ajustes puedes definir otros límites de velocidad para una franja horaria, por ejemplo para no saturar la conexión en horas de trabajo.")
        ]),
        HelpArticle(id: "deploy", title: "Desplegar y terminal SSH", symbol: "paperplane", blocks: [
            .paragraph("Publica los cambios de tu web con un clic y con red de seguridad: ves qué se va a subir antes de hacerlo y puedes deshacerlo después."),
            .steps([
                "Abre **Servidor > Despliegues** (**⌥⌘P**) y pulsa **+**.",
                "Elige la carpeta de tu Mac, el sitio y la carpeta del servidor.",
                "Pulsa **Ver cambios** para comparar con el servidor.",
                "Si todo es correcto, pulsa **Desplegar**."
            ]),
            .list([
                "Antes de subir se guarda una copia de los archivos que se van a reemplazar.",
                "**Deshacer el último** restaura esos archivos y elimina los nuevos.",
                "Los **comandos tras subir** se ejecutan por SSH en la carpeta del servidor (por ejemplo, vaciar una caché).",
                "Solo se compara por tamaño y fecha; no se borra nada del servidor."
            ]),
            .heading("Terminal SSH"),
            .paragraph("Con **Servidor > Terminal SSH** (**⌥⌘T**) lanzas comandos en la carpeta actual del servidor. Cada comando es independiente: sirve para tareas rápidas, no para programas interactivos."),
            .tip("Los despliegues y la terminal necesitan SFTP. Para guardar la contraseña, actívalo en el gestor de sitios.")
        ]),
        HelpArticle(id: "cloud", title: "Nube, Telegram e informes", symbol: "cloud", blocks: [
            .heading("Copia en la nube"),
            .paragraph("Cada copia de seguridad puede subirse además a un servicio de almacenamiento: Amazon S3, Backblaze B2, Cloudflare R2 o cualquier servicio S3 compatible, y también WebDAV (Nextcloud, por ejemplo). Se activa dentro de cada copia, en **Copia en la nube**."),
            .list([
                "Pulsa **Probar conexión** para comprobar los datos antes de la primera copia.",
                "Las claves se guardan en el Llavero.",
                "Se sube una copia sin cifrar de la última instantánea: elige un servicio de confianza."
            ]),
            .heading("Avisos por Telegram"),
            .paragraph("En **Ajustes > Herramientas** puedes poner el token de un bot de Telegram y el ID de un chat. Las notificaciones del monitor, las copias y los despliegues se reenvían también ahí."),
            .heading("Más comprobaciones del monitor"),
            .paragraph("En cada web puedes vigilar puertos TCP (por ejemplo 22 o 3306) y comprobar que el dominio tiene correo configurado: registros MX, SPF y DMARC."),
            .heading("Informe PDF"),
            .paragraph("El botón **Informe PDF** del monitor genera un resumen con la disponibilidad, el tiempo de respuesta y las caducidades de todas tus webs, listo para enviar a un cliente.")
        ]),
        HelpArticle(id: "shortcuts", title: "Atajos de macOS", symbol: "square.stack.3d.up", blocks: [
            .paragraph("ZarpaFTP añade acciones a la app **Atajos** para que automatices tareas sin abrir la ventana."),
            .list([
                "**Ejecutar una copia de seguridad**: lanza ahora la copia que elijas por su nombre.",
                "**Comprobar mis webs**: comprueba todas las webs del monitor y te dice cuántas están caídas."
            ]),
            .tip("En Atajos, busca ZarpaFTP en la lista de apps para ver las acciones. Puedes ejecutarlas a una hora fija o con un atajo de teclado.")
        ]),
        HelpArticle(id: "orbita", title: "Órbita, mi editor de código", symbol: "chevron.left.forwardslash.chevron.right", blocks: [
            .paragraph("También hago **Órbita**, un editor de código nativo para macOS, rápido y sin anuncios. Si programas las webs que subes con ZarpaFTP, puede que te guste."),
            .link(title: String(localized: "Conocer Órbita"), url: AppInfo.orbitaURL, symbol: "arrow.up.right.square")
        ]),
        HelpArticle(id: "troubleshooting", title: "Solución de problemas", symbol: "wrench.and.screwdriver", blocks: [
            .heading("«El servidor ha cerrado la conexión»"),
            .paragraph("Casi siempre significa que el servidor no ofrece SFTP en ese puerto. Muchos hostings compartidos solo admiten FTP o FTPS por el puerto 21. Usa el modo **Automático** o elige **FTPS explícito**."),
            .heading("«Rechazó el usuario o la contraseña»"),
            .paragraph("El servidor sí responde, pero los datos no son correctos. Comprueba mayúsculas y minúsculas, y que el usuario no sea el del panel de control sino el de FTP."),
            .heading("Falla el FTPS con un error de certificado"),
            .paragraph("Guarda el servidor como sitio y activa «Aceptar certificados no válidos». Úsalo solo con servidores en los que confíes."),
            .heading("«Se necesita permiso para ver esta carpeta»"),
            .paragraph("Pulsa **Conceder acceso** y elige la carpeta. Es una protección de macOS."),
            .heading("No puedo cambiar los permisos"),
            .paragraph("Algunos servidores FTP no admiten SITE CHMOD, y en otros solo el propietario puede cambiarlos. Por SFTP casi siempre funciona."),
            .heading("Las transferencias van lentas"),
            .list(["Sube el número de transferencias simultáneas en Ajustes.", "Comprueba que no tienes puesto un límite de velocidad.", "Prefiere SFTP o FTPS: muchos hostings limitan el FTP sin cifrar.", "Si hay miles de archivos pequeños, la latencia domina: es normal que tarde más que un único archivo grande."]),
            .heading("No veo archivos ocultos"),
            .paragraph("Pulsa el icono del ojo en la barra del panel, o actívalo en Ajustes > General."),
            .heading("Un servidor limita las conexiones"),
            .paragraph("Si aparecen errores al lanzar varias transferencias a la vez, baja las simultáneas a 1 o 2."),
            .paragraph("¿Sigue sin funcionar? Escríbeme y lo miramos."),
            .link(title: String(localized: "Soporte"), url: AppInfo.supportURL, symbol: "lifepreserver")
        ]),
        HelpArticle(id: "about", title: "Acerca de ZarpaFTP", symbol: "info.circle", blocks: [
            .paragraph(String(format: String(localized: "**ZarpaFTP** versión %@"), HelpContent.appVersion)),
            .paragraph("Cliente SFTP, FTPS y FTP nativo para macOS."),
            .paragraph(String(format: String(localized: "Creado por %@"), AppInfo.author)),
            .link(title: "X: \(AppInfo.xHandle)", url: AppInfo.xURL, symbol: "at"),
            .link(title: "davidvazguijarro.es/zarpaftp", url: AppInfo.webURL, symbol: "globe"),
            .link(title: String(localized: "Política de privacidad"), url: AppInfo.privacyURL, symbol: "hand.raised"),
            .heading("Software de terceros"),
            .list([
                "**Citadel** (SFTP y cliente SSH): licencia MIT",
                "**SwiftNIO SSH**: licencia Apache 2.0",
                "**SwiftNIO** y **Swift Crypto**: licencia Apache 2.0",
                "**BigInt**: licencia MIT",
                "**libcurl** (FTP y FTPS): incluida en macOS"
            ])
        ])
    ]
}
