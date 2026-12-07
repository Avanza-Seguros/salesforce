/**
 *   @name: PlantillaRespuestaGeneral
 *   @version: 1.0
 *   @creation date: 07/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Versión de una plantilla con botones de respuesta para que el cliente la reenvíe tal cual a sus
 *                 empleados: sin nombre del asegurado y con los botones {{LINK_RESPUESTA_<OPCION>}} apuntando a la liga
 *                 general de una Campaña de respuesta (RespuestaCorreo?c=<campaña>&o=<Opcion>). Las imágenes y fuentes
 *                 quedan con sus ligas públicas de esta org.
 *                 La página RespuestaCorreoPlantilla la descarga como archivo .html:
 *                 /apex/RespuestaCorreoPlantilla?p=<plantilla>&c=<campaña>
 */
public with sharing class PlantillaRespuestaGeneral {

	// «Hola, {{NOMBRE_ASEGURADO}}:» -> «Hola:»; «{{NOMBRE}}, conoce...» -> «Conoce...».
	static final Pattern NOMBRE_DESPUES = Pattern.compile('(?i),\\s*\\{\\{\\s*NOMBRE(_ASEGURADO)?\\s*\\}\\}');
	static final Pattern NOMBRE_ANTES = Pattern.compile('(?i)\\{\\{\\s*NOMBRE(_ASEGURADO)?\\s*\\}\\}\\s*,\\s*(\\S)');

	/** HTML de la plantilla o el aviso de qué falta. */
	public String html { get; private set; }
	/** Tipo de contenido de la página: descarga como <plantilla>.html. */
	public String tipo { get; private set; }

	public PlantillaRespuestaGeneral() {
		Map<String, String> p = ApexPages.currentPage().getParameters();
		String plantilla = p.get('p') == null ? '' : p.get('p').trim();
		try {
			html = generar(plantilla, p.get('c'));
			tipo = 'text/html#' + plantilla.replaceAll('[^A-Za-z0-9_]', '') + '.html';
		} catch (PlantillaException e) {
			html = '<!DOCTYPE html><html><head><meta charset="utf-8"/></head><body style="font-family:Arial;padding:24px;"><p>'
				+ e.getMessage().replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;') + '</p></body></html>';
			tipo = 'text/html';
		}
	}

	public class PlantillaException extends Exception {}

	/**
	 * @creation date: 07/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma la versión general de la plantilla.
	 * @param plantilla: nombre API de la plantilla (por ejemplo Derecho_Conversion_Luxoft_ES).
	 * @param clave: nombre API de la Campaña de respuesta (por ejemplo Derecho_Conversion_Luxoft).
	 * @return HTML listo para enviar.
	 */
	public static String generar(String plantilla, String clave) {
		Campana_Respuesta__mdt c = RespuestaCorreoController.campana(clave);
		if (c == null) { throw new PlantillaException('No existe la campaña de respuesta «' + clave + '».'); }
		List<EmailTemplate> ts = String.isBlank(plantilla) ? new List<EmailTemplate>()
			: [SELECT HtmlValue FROM EmailTemplate WHERE DeveloperName = :plantilla.trim() LIMIT 1];
		if (ts.isEmpty() || String.isBlank(ts[0].HtmlValue)) { throw new PlantillaException('No existe la plantilla «' + plantilla + '».'); }
		String h = sinNombre(ts[0].HtmlValue);
		Map<String, String> opciones = RespuestaCorreoController.opciones(new List<String>{ h });
		if (opciones.isEmpty()) { throw new PlantillaException('La plantilla «' + plantilla + '» no tiene botones de respuesta.'); }
		String base = RespuestaCorreoController.ligaBase() + '?c=' + c.DeveloperName + '&o=';
		Map<String, String> v = new Map<String, String>();
		for (String o : opciones.keySet()) { v.put('LINK_RESPUESTA_' + o, base + EncodingUtil.urlEncode(opciones.get(o), 'UTF-8')); }
		return PlantillaCorreo.llenar(h, v, null, true);
	}

	/**
	 * @creation date: 07/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Quita el nombre del asegurado de saludos y títulos.
	 * @param texto: asunto o HTML.
	 * @return texto sin {{NOMBRE}} ni {{NOMBRE_ASEGURADO}}.
	 */
	public static String sinNombre(String texto) {
		if (String.isBlank(texto)) { return texto; }
		String r = NOMBRE_DESPUES.matcher(texto).replaceAll('');
		Matcher m = NOMBRE_ANTES.matcher(r);
		String salida = '';
		Integer desde = 0;
		while (m.find()) {
			salida += r.substring(desde, m.start()) + m.group(2).toUpperCase();
			desde = m.end();
		}
		return salida + r.substring(desde);
	}
}
