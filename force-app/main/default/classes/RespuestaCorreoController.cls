/**
 *   @name: RespuestaCorreoController
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Respuestas de los asegurados a los correos con botones (por ejemplo «Contrata aquí» / «Cancela aquí»
 *                 del derecho de conversión).
 *                 - Al enviar (EnvioPlantillaClienteBatch), cada correo lleva su propia liga con un código aleatorio
 *                   y se crea un registro Respuesta_Correo__c sin respuesta. Los botones de la plantilla son los
 *                   marcadores {{LINK_RESPUESTA_<OPCION>}}, donde OPCION es un valor de Respuesta__c (CONTRATAR,
 *                   CANCELAR). Si la plantilla agrega «&l=en» a la liga, la página sale en inglés.
 *                 - La liga abre la página pública RespuestaCorreo del sitio Avanza Empresas. La página no guarda nada
 *                   al abrirse (los filtros de correo abren las ligas solos): pide confirmar y guarda al dar clic en
 *                   Confirmar. Si el asegurado cambia de opinión, queda la última respuesta y el historial las guarda todas.
 *                 Sin sharing: la página la usa el usuario invitado del sitio, que solo llega a la respuesta de su código.
 */
public without sharing class RespuestaCorreoController {

	/** Sitio donde se publica la página (nombre API del sitio de Visualforce). */
	public static final String SITIO = 'Avanza_Empresas';
	public static final String PAGINA = 'RespuestaCorreo';
	static final String PREFIJO = 'LINK_RESPUESTA_';
	static final Pattern MARCADOR = Pattern.compile('(?i)\\{\\{\\s*LINK_RESPUESTA_([A-Z0-9]+)\\s*\\}\\}');
	static final Pattern FORMATO_CODIGO = Pattern.compile('^[0-9a-f]{32}$');
	static final String ZONA = 'America/Mexico_City';

	// Cómo se lee cada opción en inglés (en español se usa la etiqueta del valor).
	static final Map<String, String> EN = new Map<String, String>{ 'Contratar' => 'Sign up', 'Cancelar' => 'Cancel' };

	/** confirmar, gracias o invalida. */
	public String estado { get; private set; }
	public Boolean ingles { get; private set; }
	/** Textos de la página en el idioma de la liga. */
	public Map<String, String> t { get; private set; }
	/** Logo blanco de Avanza (documento público de los correos). */
	public String logo {
		get {
			if (logo == null) {
				String l = PlantillaCorreo.recursos().get('IMG_LOGO_AVANZA_BLANCO');
				logo = l == null ? '' : l;
			}
			return logo;
		}
		private set;
	}

	private String codigo;
	private String opcion;

	public RespuestaCorreoController() {
		Map<String, String> p = ApexPages.currentPage().getParameters();
		ingles = p.get('l') != null && p.get('l').trim().equalsIgnoreCase('en');
		codigo = p.get('t') == null ? '' : p.get('t').trim().toLowerCase();
		opcion = valorOpcion(p.get('o'));
		Respuesta_Correo__c r = buscar();
		if (r == null || opcion == null) {
			mostrar('invalida', null);
		} else {
			mostrar('confirmar', r);
		}
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Guarda la opción de la liga como respuesta del asegurado y la agrega al historial.
	 * @return null (la misma página muestra el agradecimiento).
	 */
	public PageReference confirmar() {
		Respuesta_Correo__c r = buscar();
		if (r == null || opcion == null) {
			mostrar('invalida', null);
			return null;
		}
		Datetime ahora = Datetime.now();
		String linea = ahora.format('dd/MM/yyyy HH:mm', ZONA) + ' · ' + opcion;
		String historial = String.isBlank(r.Historial__c) ? linea : r.Historial__c + '\n' + linea;
		r.Respuesta__c = opcion;
		r.Fecha_Respuesta__c = ahora;
		r.Historial__c = historial.right(5000);
		update r;
		mostrar('gracias', r);
		return null;
	}

	private Respuesta_Correo__c buscar() {
		if (!FORMATO_CODIGO.matcher(codigo).matches()) { return null; }
		List<Respuesta_Correo__c> rs = [
			SELECT Id, Respuesta__c, Fecha_Respuesta__c, Historial__c, Contacto__r.FirstName, Contacto__r.Name
			FROM Respuesta_Correo__c WHERE Token__c = :codigo LIMIT 1
		];
		return rs.isEmpty() ? null : rs[0];
	}

	private void mostrar(String nuevoEstado, Respuesta_Correo__c r) {
		estado = nuevoEstado;
		String nombre = '';
		if (r != null && r.Contacto__r != null) {
			nombre = String.isNotBlank(r.Contacto__r.FirstName) ? r.Contacto__r.FirstName
				: RenovacionGmmContributoria.primerNombre(r.Contacto__r.Name);
			nombre = RenovacionGmmContributoria.nombreVisible(nombre);
		}
		String saludo = String.isBlank(nombre) ? '' : ', ' + nombre;
		String elegida = etiqueta(opcion);
		String previa = '';
		if (r != null && estado == 'confirmar' && r.Respuesta__c != null) {
			String fecha = r.Fecha_Respuesta__c == null ? '' : r.Fecha_Respuesta__c.format('dd/MM/yyyy', ZONA);
			previa = ingles
				? 'You had already answered “' + etiqueta(r.Respuesta__c) + '”' + (fecha == '' ? '' : ' on ' + fecha) + '. If you confirm, we will update your answer.'
				: 'Ya nos habías respondido «' + etiqueta(r.Respuesta__c) + '»' + (fecha == '' ? '' : ' el ' + fecha) + '. Si confirmas, cambiamos tu respuesta.';
		}
		t = ingles ? new Map<String, String>{
			'titulo' => estado == 'invalida' ? 'This link is not valid' : (estado == 'gracias' ? 'Thank you' + saludo + '!' : 'Hi' + saludo),
			'texto' => estado == 'invalida'
				? 'Make sure you opened the full link from your email. If the problem continues, reply to the email you received.'
				: (estado == 'gracias' ? 'We recorded your answer: ' + elegida + '.' : 'You chose: ' + elegida + '. Confirm your answer so we can record it.'),
			'previa' => previa,
			'nota' => estado == 'gracias' ? 'If you change your mind, open the email again and choose the other option.' : '',
			'boton' => 'Confirm',
			'pestana' => 'Your answer · Avanza Seguro'
		} : new Map<String, String>{
			'titulo' => estado == 'invalida' ? 'Esta liga no es válida' : (estado == 'gracias' ? '¡Gracias' + saludo + '!' : 'Hola' + saludo),
			'texto' => estado == 'invalida'
				? 'Revisa que la hayas abierto completa desde tu correo. Si el problema sigue, responde al correo que recibiste.'
				: (estado == 'gracias' ? 'Registramos tu respuesta: ' + elegida + '.' : 'Elegiste: ' + elegida + '. Confirma tu respuesta para que la registremos.'),
			'previa' => previa,
			'nota' => estado == 'gracias' ? 'Si cambias de opinión, abre de nuevo el correo y elige la otra opción.' : '',
			'boton' => 'Confirmar',
			'pestana' => 'Tu respuesta · Avanza Seguro'
		};
	}

	private String etiqueta(String valor) {
		if (valor == null) { return ''; }
		if (ingles && EN.containsKey(valor)) { return EN.get(valor); }
		for (Schema.PicklistEntry pe : Respuesta_Correo__c.Respuesta__c.getDescribe().getPicklistValues()) {
			if (pe.getValue() == valor) { return pe.getLabel(); }
		}
		return valor;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Valor activo de Respuesta__c que corresponde a una opción (sin importar mayúsculas).
	 * @param o: opción, por ejemplo CONTRATAR.
	 * @return el valor (Contratar) o null si no existe.
	 */
	public static String valorOpcion(String o) {
		if (String.isBlank(o)) { return null; }
		for (Schema.PicklistEntry pe : Respuesta_Correo__c.Respuesta__c.getDescribe().getPicklistValues()) {
			if (pe.isActive() && pe.getValue().equalsIgnoreCase(o.trim())) { return pe.getValue(); }
		}
		return null;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Opciones de respuesta que usa una plantilla: los {{LINK_RESPUESTA_<OPCION>}} con un valor válido.
	 * @param textos: asunto, HTML y texto de la plantilla.
	 * @return { OPCION en mayúsculas: valor de Respuesta__c }; vacío si la plantilla no tiene botones de respuesta.
	 */
	public static Map<String, String> opciones(List<String> textos) {
		Map<String, String> r = new Map<String, String>();
		for (String s : textos) {
			if (String.isBlank(s) || !s.containsIgnoreCase(PREFIJO)) { continue; }
			Matcher m = MARCADOR.matcher(s);
			while (m.find()) {
				String o = m.group(1).toUpperCase();
				String v = valorOpcion(o);
				if (v != null) { r.put(o, v); }
			}
		}
		return r;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Dirección pública de la página de respuesta en el sitio Avanza Empresas de esta org.
	 * @return https://.../empresas/RespuestaCorreo
	 */
	public static String ligaBase() {
		for (Site s : [SELECT Id FROM Site WHERE Name = :SITIO LIMIT 1]) {
			for (SiteDetail d : [SELECT SecureUrl FROM SiteDetail WHERE DurableId = :s.Id LIMIT 1]) {
				if (String.isNotBlank(d.SecureUrl)) { return d.SecureUrl.removeEnd('/') + '/' + PAGINA; }
			}
		}
		return 'https://' + DomainCreator.getExperienceCloudSitesHostname() + '/empresas/' + PAGINA;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Código aleatorio para la liga de un correo.
	 * @return 32 caracteres hexadecimales.
	 */
	public static String nuevoCodigo() {
		return EncodingUtil.convertToHex(Crypto.generateAesKey(128));
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Valores de los marcadores de respuesta de un correo.
	 * @param base: ligaBase().
	 * @param codigo: código del correo.
	 * @param opciones: opciones(...).
	 * @return { LINK_RESPUESTA_OPCION: liga }.
	 */
	public static Map<String, String> ligas(String base, String codigo, Map<String, String> opciones) {
		Map<String, String> r = new Map<String, String>();
		for (String o : opciones.keySet()) {
			r.put(PREFIJO + o, base + '?t=' + codigo + '&o=' + EncodingUtil.urlEncode(opciones.get(o), 'UTF-8'));
		}
		return r;
	}
}
