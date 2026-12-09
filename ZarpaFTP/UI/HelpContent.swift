import Foundation

enum HelpBlock {
    case paragraph(String)
    case heading(String)
    case steps([String])
    case tip(String)
    case warning(String)
    case shortcuts([(keys: String, action: String)])
    case list([String])

    var plainText: String {
        switch self {
        case .paragraph(let s), .heading(let s), .tip(let s), .warning(let s): return s
        case .steps(let a), .list(let a): return a.joined(separator: " ")
        case .shortcuts(let a): return a.map { $0.keys + " " + $0.action }.joined(separator: " ")
        }
    }
}

struct HelpArticle: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let blocks: [HelpBlock]

    var searchableText: String { title + " " + blocks.map(\.plainText).joined(separator: " ") }
}

enum HelpContent {
    static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    static let articles: [HelpArticle] = [
        HelpArticle(id: "start", title: "Primeros pasos", symbol: "flag", blocks: [
            .paragraph("ZarpaFTP muestra tu Mac a la izquierda y el servidor a la derecha. Transferir es arrastrar archivos de un lado al otro."),
            .steps([
                "Escribe el **servidor**, tu **usuario** y tu **contraseña** en la barra superior.",
                "Deja el protocolo en **Automático** y pulsa **Conectar**.",
                "Cuando se abra el panel derecho, arrastra archivos entre los paneles, o usa los botones **Subir** y **Descargar**.",
                "Sigue el progreso en el panel **Transferencias**, abajo."
            ]),
            .tip("Si solo vas a conectarte una vez, no hace falta guardar nada. Para servidores que usas a menudo, pulsa el botón + de la barra para guardarlos."),
            .paragraph("La primera vez, macOS te pedirá permiso para ver tus carpetas. Es normal: es el sandbox de la App Store, que protege tus archivos.")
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
            .paragraph("Abre el gestor con **⌘K**. Allí puedes crear, duplicar y borrar sitios, y **importar los de FileZilla** desde su archivo sitemanager.xml. Las contraseñas se guardan en el Llavero de macOS, nunca en un archivo."),
            .tip("Si dejas desmarcada «Guardar contraseña en el Llavero», ZarpaFTP te la pedirá en cada conexión.")
        ]),
        HelpArticle(id: "files", title: "Archivos y paneles", symbol: "rectangle.split.2x1", blocks: [
            .paragraph("Cada panel tiene botones de atrás, adelante, carpeta superior y actualizar; una barra de ruta editable, un filtro y un interruptor para mostrar archivos ocultos."),
            .list([
                "**Doble clic** en una carpeta la abre. En un archivo, lo sube o lo descarga según el panel.",
                "**Clic en la cabecera** de una columna ordena la lista.",
                "**Clic derecho** abre el menú: renombrar, nueva carpeta, copiar ruta, mostrar en Finder y eliminar.",
                "**Arrastra** archivos entre paneles, o desde Finder al panel del servidor."
            ]),
            .heading("Borrar"),
            .paragraph("En tu Mac, los archivos van a la **Papelera** y se pueden recuperar. En el servidor, el borrado es **definitivo** y recursivo para carpetas, por eso se pide confirmación (puedes desactivarla en Ajustes)."),
            .heading("Permisos de carpetas"),
            .paragraph("Si al abrir una carpeta ves «ZarpaFTP necesita tu permiso», pulsa **Conceder acceso** y elígela. Queda recordado. Puedes revisar y quitar accesos en Ajustes > General.")
        ]),
        HelpArticle(id: "transfers", title: "Transferencias", symbol: "arrow.up.arrow.down", blocks: [
            .paragraph("Todo lo que subes o descargas pasa por la cola. Verás el progreso, la velocidad y el estado de cada archivo."),
            .list([
                "**Carpetas completas**: se recorren y se transfieren con toda su estructura.",
                "**Simultáneas**: por defecto 2, hasta 8 (Ajustes > Transferencias). Cada una usa su propia conexión.",
                "**Reintentar**: las fallidas se pueden reintentar una a una o todas a la vez.",
                "**Cancelar**: una transferencia, o todas."
            ]),
            .heading("Si el archivo ya existe"),
            .paragraph("Puedes elegir qué hacer siempre en Ajustes, o que ZarpaFTP pregunte:"),
            .list(["**Sobrescribir** el archivo del destino", "**Omitir** el archivo", "**Reanudar** desde donde se quedó, si el destino es más pequeño", "**Renombrar** el nuevo, por ejemplo «informe (2).pdf»"]),
            .tip("Si se corta una transferencia grande, vuelve a lanzarla y elige **Reanudar**: continuará desde donde se quedó."),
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
            .paragraph("ZarpaFTP **no recopila datos**, no tiene publicidad y no usa servicios de análisis. Toda la información (sitios, huellas, ajustes) se queda en tu Mac.")
        ]),
        HelpArticle(id: "shortcuts", title: "Atajos de teclado", symbol: "command", blocks: [
            .shortcuts([
                ("⌘K", "Abrir el gestor de sitios"),
                ("⌥⌘D", "Desconectar"),
                ("⌘U", "Subir los archivos seleccionados"),
                ("⌘D", "Descargar los archivos seleccionados"),
                ("⌘R", "Actualizar los dos paneles"),
                ("⌘N", "Nueva ventana (otra conexión)"),
                ("⌘,", "Ajustes"),
                ("⌘?", "Abrir esta ayuda"),
                ("Supr", "Eliminar la selección"),
                ("Intro", "Conectar (en la barra superior)")
            ])
        ]),
        HelpArticle(id: "troubleshooting", title: "Solución de problemas", symbol: "wrench.and.screwdriver", blocks: [
            .heading("«El servidor ha cerrado la conexión»"),
            .paragraph("Casi siempre significa que el servidor no ofrece SFTP en ese puerto. Muchos hostings compartidos (OVH, por ejemplo) solo admiten FTP o FTPS por el puerto 21. Usa el modo **Automático** o elige **FTPS explícito**."),
            .heading("«Rechazó el usuario o la contraseña»"),
            .paragraph("El servidor sí responde, pero los datos no son correctos. Comprueba mayúsculas y minúsculas, y que el usuario no sea el del panel de control sino el de FTP."),
            .heading("Falla el FTPS con un error de certificado"),
            .paragraph("Guarda el servidor como sitio y activa «Aceptar certificados no válidos». Úsalo solo con servidores en los que confíes."),
            .heading("«Se necesita permiso para ver esta carpeta»"),
            .paragraph("Pulsa **Conceder acceso** y elige la carpeta. Es una protección de macOS."),
            .heading("Las transferencias van lentas"),
            .list(["Sube el número de transferencias simultáneas en Ajustes.", "Prefiere SFTP o FTPS: muchos hostings limitan el FTP sin cifrar.", "Si hay miles de archivos pequeños, la latencia domina: es normal que tarde más que un único archivo grande."]),
            .heading("No veo archivos ocultos"),
            .paragraph("Pulsa el icono del ojo en la barra del panel, o actívalo en Ajustes > General."),
            .heading("Un servidor limita las conexiones"),
            .paragraph("Si aparecen errores al lanzar varias transferencias a la vez, baja las simultáneas a 1 o 2.")
        ]),
        HelpArticle(id: "about", title: "Acerca de ZarpaFTP", symbol: "info.circle", blocks: [
            .paragraph("**ZarpaFTP** versión \(HelpContent.appVersion)"),
            .paragraph("Cliente SFTP, FTPS y FTP nativo para macOS. Creado por David Vaz Guijarro."),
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
