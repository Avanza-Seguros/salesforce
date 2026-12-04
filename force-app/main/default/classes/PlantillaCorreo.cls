/**
 *   @name: PlantillaCorreo
 *   @version: 1.0
 *   @creation date: 30/11/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Llena las plantillas de correo con marcadores, para que ningún dato del cliente o del asegurado quede
 *                 escrito en la plantilla:
 *                 - {{MARCADOR}}: su valor (en HTML se escapa y cada renglón va en su línea). Da igual si se escribe en
 *                   mayúsculas o minúsculas ({{Nombre}} = {{NOMBRE}}). {{MARCADOR_URL}} es el mismo valor codificado para
 *                   ir dentro de una liga (mailto:, wa.me...).
 *                 - <!-- REPETIR:NOMBRE --> ... <!-- FIN:NOMBRE -->: se repite una vez por cada fila de esa lista (sin
 *                   filas se quita).
 *                 - <!-- SI:MARCADOR --> ... <!-- FIN:MARCADOR -->: solo queda si el marcador tiene valor (por ejemplo una
 *                   sección cuya liga o imagen todavía no existe).
 *                 - {{IMG_NOMBRE}}: liga pública de la imagen «Correo_GMM_Nombre» de la carpeta de documentos Correos
 *                   Avanza; {{LINK_NOMBRE}}: la liga del documento de tipo liga «Correo_GMM_Liga_Nombre» de esa carpeta;
 *                   {{FUENTE_NOMBRE}}: la fuente del recurso estático «Correo_Fuente_Nombre».
 *                 Un {{LINK_...}} sin valor queda como «#», cualquier otro marcador sin valor se quita y una imagen sin liga
 *                 se quita del correo.
 *                 Sin sharing: lee los documentos públicos de las imágenes también cuando se envía desde el sitio.
 */
public without sharing class PlantillaCorreo {

	static final Pattern MARCADOR = Pattern.compile('\\{\\{\\s*([A-Za-z0-9_]+)\\s*\\}\\}');
	static final Pattern IMG_VACIA = Pattern.compile('(?i)<img\\b[^>]*\\bsrc\\s*=\\s*(""|\'\')[^>]*>');
	static final String PREFIJO_DOC = 'Correo_GMM_';
	static final String PREFIJO_LIGA = 'Liga_';
	// Ligas de imágenes, ligas y fuentes: se leen una vez por transacción.
	static Map<String, String> recursos;

	/**
	 * @creation date: 30/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llena el texto (asunto o cuerpo) de la plantilla.
	 * @param texto: asunto o HTML de la plantilla.
	 * @param valores: { MARCADOR: valor }.
	 * @param filas: { NOMBRE: filas } de los bloques REPETIR (puede ser null).
	 * @param html: true si es el cuerpo HTML (escapa los valores y procesa bloques e imágenes).
	 * @return texto llenado.
	 */
	public static String llenar(String texto, Map<String, String> valores, Map<String, List<Map<String, String>>> filas, Boolean html) {
		if (String.isBlank(texto) || (!texto.contains('{{') && !texto.contains('<!--'))) { return texto; }
		Map<String, String> v = new Map<String, String>();
		if (valores != null) { for (String k : valores.keySet()) { v.put(k.toUpperCase(), valores.get(k)); } }
		String r = mayusculas(texto);
		if (html && (r.contains('{{IMG_') || r.contains('{{LINK_') || r.contains('{{FUENTE_') || r.contains(':IMG_') || r.contains(':LINK_'))) {
			Map<String, String> rec = recursos();
			for (String k : rec.keySet()) { if (String.isBlank(v.get(k))) { v.put(k, rec.get(k)); } }
		}
		if (html) {
			r = bloques(r, 'REPETIR', v, filas);
			r = bloques(r, 'SI', v, filas);
		}
		r = reemplazar(r, v, html);
		r = r.replaceAll('\\{\\{LINK_[A-Z0-9_]+\\}\\}', '#');
		r = r.replaceAll('\\{\\{[A-Z0-9_]+\\}\\}', '');
		if (html) { r = IMG_VACIA.matcher(r).replaceAll(''); }
		return r;
	}

	// {{ nombre }} -> {{NOMBRE}}.
	@TestVisible
	private static String mayusculas(String t) {
		Matcher m = MARCADOR.matcher(t);
		List<String> partes = new List<String>();
		Integer ultimo = 0;
		while (m.find()) {
			partes.add(t.substring(ultimo, m.start()));
			partes.add('{{' + m.group(1).toUpperCase() + '}}');
			ultimo = m.end();
		}
		if (partes.isEmpty()) { return t; }
		partes.add(t.substring(ultimo));
		return String.join(partes, '');
	}

	private static String reemplazar(String t, Map<String, String> v, Boolean html) {
		if (!t.contains('{{')) { return t; }
		String r = t;
		for (String k : v.keySet()) {
			String valor = v.get(k) == null ? '' : v.get(k);
			if (r.contains('{{' + k + '_URL}}')) {
				r = r.replace('{{' + k + '_URL}}', EncodingUtil.urlEncode(valor, 'UTF-8').replace('+', '%20'));
			}
			if (!r.contains('{{' + k + '}}')) { continue; }
			// Las ligas, imágenes y fuentes ya vienen listas para el HTML.
			Boolean liga = k.startsWith('IMG_') || k.startsWith('LINK_') || k.startsWith('FUENTE_');
			if (html && !liga) {
				valor = valor.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;').replace('"', '&quot;').replace('\n', '<br>');
			} else if (html) {
				valor = valor.replace('"', '%22');
			}
			r = r.replace('{{' + k + '}}', valor);
		}
		return r;
	}

	// Bloques <!-- TIPO:NOMBRE --> ... <!-- FIN:NOMBRE -->: REPETIR por fila o SI con valor.
	private static String bloques(String t, String tipo, Map<String, String> v, Map<String, List<Map<String, String>>> filas) {
		String abre = '<!-- ' + tipo + ':';
		String r = t;
		Integer desde = 0;
		while (true) {
			Integer i = r.indexOf(abre, desde);
			if (i < 0) { break; }
			Integer finAbre = r.indexOf('-->', i);
			if (finAbre < 0) { break; }
			String nombre = r.substring(i + abre.length(), finAbre).trim().toUpperCase();
			String cierre = '<!-- FIN:' + nombre + ' -->';
			Integer j = r.indexOf(cierre, finAbre);
			if (j < 0) { desde = finAbre; continue; }
			String dentro = r.substring(finAbre + 3, j);
			String nuevo;
			if (tipo == 'SI') {
				nuevo = String.isNotBlank(v.get(nombre)) ? dentro : '';
			} else {
				List<String> repetidas = new List<String>();
				List<Map<String, String>> lista = filas == null ? null : filas.get(nombre);
				if (lista != null) {
					for (Map<String, String> f : lista) {
						// La fila ve sus valores y los del correo.
						Map<String, String> fila = new Map<String, String>(v);
						for (String k : f.keySet()) { fila.put(k.toUpperCase(), f.get(k)); }
						repetidas.add(bloques(reemplazar(dentro, fila, true), 'SI', fila, null));
					}
				}
				nuevo = String.join(repetidas, '');
			}
			r = r.left(i) + nuevo + r.substring(j + cierre.length());
			desde = i + nuevo.length();
		}
		return r;
	}

	/**
	 * @creation date: 30/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Ligas públicas de las imágenes (IMG_), ligas (LINK_) y fuentes (FUENTE_) de los correos.
	 * @return { MARCADOR: liga }.
	 */
	public static Map<String, String> recursos() {
		if (recursos != null) { return recursos; }
		recursos = new Map<String, String>();
		String dominio = Url.getOrgDomainUrl().toExternalForm();
		String org = UserInfo.getOrganizationId().left(15);
		for (Document d : [
			SELECT Id, DeveloperName, Type, Url FROM Document
			WHERE DeveloperName LIKE 'Correo_GMM_%' AND IsPublic = true LIMIT 500
		]) {
			if (!d.DeveloperName.startsWith(PREFIJO_DOC)) { continue; }
			String nombre = d.DeveloperName.substring(PREFIJO_DOC.length());
			if (nombre.startsWith(PREFIJO_LIGA)) {
				if (String.isNotBlank(d.Url)) { recursos.put('LINK_' + nombre.substring(PREFIJO_LIGA.length()).toUpperCase(), d.Url); }
			} else {
				recursos.put('IMG_' + nombre.toUpperCase(), dominio + '/servlet/servlet.ImageServer?id=' + String.valueOf(d.Id).left(15) + '&oid=' + org);
			}
		}
		String sitio;
		try { sitio = 'https://' + DomainCreator.getExperienceCloudSitesHostname(); } catch (Exception e) { sitio = null; }
		if (sitio != null) {
			for (StaticResource s : [SELECT Name FROM StaticResource WHERE Name LIKE 'Correo_Fuente_%' LIMIT 50]) {
				if (!s.Name.startsWith('Correo_Fuente_')) { continue; }
				recursos.put(s.Name.substringAfter('Correo_').toUpperCase(), sitio + '/resource/' + s.Name);
			}
		}
		return recursos;
	}

	/**
	 * @creation date: 30/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Fecha como se lee en el correo (dd/mm/aaaa), sin depender del idioma del usuario.
	 * @param d: fecha.
	 * @return texto, o '' si no hay fecha.
	 */
	public static String fecha(Date d) {
		return d == null ? '' : String.valueOf(d.day()).leftPad(2, '0') + '/' + String.valueOf(d.month()).leftPad(2, '0') + '/' + d.year();
	}

	/**
	 * @creation date: 30/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Un renglón del detalle de un cambio («Dato: antes → ahora») como fila de la plantilla.
	 * @param renglon: renglón del detalle del movimiento.
	 * @return { DATO, ANTES, AHORA }.
	 */
	public static Map<String, String> filaCambio(String renglon) {
		String l = renglon == null ? '' : renglon.trim();
		Integer dos = l.indexOf(':');
		Integer flecha = l.indexOf('→');
		if (dos < 0 || flecha < dos) { return new Map<String, String>{ 'DATO' => l, 'ANTES' => '', 'AHORA' => '' }; }
		return new Map<String, String>{
			'DATO' => l.left(dos).trim(),
			'ANTES' => l.substring(dos + 1, flecha).trim(),
			'AHORA' => l.substring(flecha + 1).trim()
		};
	}
}
