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
 *                 - Liga general (?c=<campaña>&o=<OPCION>): para correos que el cliente reenvía tal cual a sus empleados,
 *                   sin liga personal (Campana_Respuesta__mdt). La página pide el correo y el nombre, guarda o reutiliza
 *                   la respuesta de ese correo en la campaña (Plantilla__c = campaña) y le manda a ese correo la plantilla
 *                   Confirmar_Respuesta_ES/EN con su liga personal: la respuesta solo queda al confirmar desde ahí, así
 *                   nadie puede responder por otro. El historial anota cada vez que se pidió confirmar.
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
	static final Pattern FORMATO_CLAVE = Pattern.compile('^[A-Za-z][A-Za-z0-9_]{0,39}$');
	static final Pattern FORMATO_CORREO = Pattern.compile('^[a-z0-9._%+\'-]+@[a-z0-9-]+(\\.[a-z0-9-]+)*\\.[a-z]{2,}$');
	/** Minutos antes de volver a mandar el correo de confirmación a la misma dirección. */
	@TestVisible static final Integer ESPERA_MINUTOS = 2;
	/** Respuestas nuevas por campaña y por día desde la liga general (freno contra abusos). */
	@TestVisible static Integer maximoDiario = 2000;
	/** Pruebas: campañas en memoria en lugar de los registros de Campana_Respuesta__mdt. */
	@TestVisible static Map<String, Campana_Respuesta__mdt> campanasPrueba;

	// Cómo se lee cada opción en inglés (en español se usa la etiqueta del valor).
	static final Map<String, String> EN = new Map<String, String>{ 'Contratar' => 'Sign up', 'Cancelar' => 'Cancel' };

	/** confirmar, gracias o invalida; con la liga general: identificar, enviado o cerrada. */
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

	/** Liga general: lo que escribe la persona. */
	public String correo { get; set; }
	public String nombre { get; set; }
	/** Campo oculto: solo lo llenan los robots. */
	public String trampa { get; set; }
	/** Liga general: qué corregir en el formulario. */
	public String error { get; private set; }
	/** Para la página: qué recuadros llevan texto. */
	public Boolean hayPrevia { get { return t != null && String.isNotBlank(t.get('previa')); } }
	public Boolean hayNota { get { return t != null && String.isNotBlank(t.get('nota')); } }
	public Boolean hayError { get { return String.isNotBlank(error); } }

	private String codigo;
	private String opcion;
	private String clave;
	private Campana_Respuesta__mdt campana;

	public RespuestaCorreoController() {
		Map<String, String> p = ApexPages.currentPage().getParameters();
		ingles = p.get('l') != null && p.get('l').trim().equalsIgnoreCase('en');
		codigo = p.get('t') == null ? '' : p.get('t').trim().toLowerCase();
		opcion = valorOpcion(p.get('o'));
		if (String.isBlank(p.get('t')) && String.isNotBlank(p.get('c'))) {
			campana = campana(p.get('c'));
			clave = campana == null ? null : campana.DeveloperName;
			mostrar(campana == null || opcion == null ? 'invalida' : (campana.Activa__c ? 'identificar' : 'cerrada'), null);
			return;
		}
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
		r.Respuesta__c = opcion;
		r.Fecha_Respuesta__c = ahora;
		r.Historial__c = agregar(r.Historial__c, ahora, opcion);
		update r;
		mostrar('gracias', r);
		return null;
	}

	/**
	 * @creation date: 07/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Liga general: guarda (o reutiliza) la respuesta del correo que escribió la persona en la campaña y le
	 *               manda a ese correo su liga para confirmar. Aún no registra la opción: eso pasa al confirmar.
	 * @return null (la misma página dice que revise su correo o qué corregir).
	 */
	public PageReference solicitar() {
		error = null;
		if (campana == null || opcion == null) {
			mostrar('invalida', null);
			return null;
		}
		if (!campana.Activa__c) {
			mostrar('cerrada', null);
			return null;
		}
		correo = correo == null ? '' : correo.trim().toLowerCase();
		nombre = nombre == null ? '' : nombre.normalizeSpace();
		if (String.isNotBlank(trampa)) {
			mostrar('enviado', null);
			return null;
		}
		if (correo.length() > 80 || !FORMATO_CORREO.matcher(correo).matches()) {
			return corregir('Escribe un correo válido.', 'Enter a valid email address.');
		}
		if (!dominioPermitido(correo)) {
			return corregir('Escribe tu correo de la empresa (' + dominiosVisibles() + ').',
				'Enter your company email address (' + dominiosVisibles() + ').');
		}
		if (nombre.length() < 3) {
			return corregir('Escribe tu nombre completo.', 'Enter your full name.');
		}
		Datetime ahora = Datetime.now();
		List<Respuesta_Correo__c> rs = [
			SELECT Id, Token__c, Correo__c, Historial__c, Fecha_Solicitud__c, Nombre_Indicado__c, Contacto__r.FirstName, Contacto__r.Name
			FROM Respuesta_Correo__c WHERE Plantilla__c = :clave AND Correo__c = :correo ORDER BY CreatedDate LIMIT 1
		];
		Respuesta_Correo__c r = rs.isEmpty() ? null : rs[0];
		if (r != null && r.Fecha_Solicitud__c != null && r.Fecha_Solicitud__c > ahora.addMinutes(-ESPERA_MINUTOS)) {
			// Ya va en camino: no se repite el correo por dar clic dos veces.
			mostrar('enviado', r);
			return null;
		}
		if (r == null) {
			if ([SELECT COUNT() FROM Respuesta_Correo__c WHERE Plantilla__c = :clave AND CreatedDate = TODAY] >= maximoDiario) {
				return corregir('Por ahora no podemos recibir más respuestas. Intenta de nuevo mañana.',
					'We cannot receive more answers right now. Please try again tomorrow.');
			}
			r = new Respuesta_Correo__c(Token__c = nuevoCodigo(), Plantilla__c = clave, Correo__c = correo, Cuenta__c = cuenta(campana.Cliente__c));
		}
		r.Nombre_Indicado__c = nombre.left(120);
		r.Fecha_Solicitud__c = ahora;
		r.Historial__c = agregar(r.Historial__c, ahora, 'Pidió confirmar ' + opcion + ' desde la liga general (' + nombre.left(80) + ')');
		upsert r;
		if (!enviarConfirmacion(r)) {
			update new Respuesta_Correo__c(Id = r.Id, Fecha_Solicitud__c = null);
			return corregir('No pudimos enviarte el correo. Intenta de nuevo en unos minutos.',
				'We could not send you the email. Please try again in a few minutes.');
		}
		mostrar('enviado', r);
		return null;
	}

	private PageReference corregir(String es, String en) {
		error = ingles ? en : es;
		mostrar('identificar', null);
		return null;
	}

	// Manda la plantilla Confirmar_Respuesta_ES/EN con la liga personal de la respuesta.
	private Boolean enviarConfirmacion(Respuesta_Correo__c r) {
		String plantilla = 'Confirmar_Respuesta_' + (ingles ? 'EN' : 'ES');
		List<EmailTemplate> ts = [SELECT Subject, HtmlValue FROM EmailTemplate WHERE DeveloperName = :plantilla LIMIT 1];
		if (ts.isEmpty()) {
			System.debug(LoggingLevel.WARN, 'No se encontró la plantilla ' + plantilla + '.');
			return false;
		}
		String liga = ligaPagina() + '?t=' + r.Token__c + '&o=' + EncodingUtil.urlEncode(opcion, 'UTF-8') + (ingles ? '&l=en' : '');
		String pila = RenovacionGmmContributoria.nombreVisible(nombre.split(' ')[0]);
		Map<String, String> v = new Map<String, String>{
			'SALUDO' => (ingles ? 'Hi' : 'Hola') + (String.isBlank(pila) ? '' : ', ' + pila) + ':',
			'TITULO' => titulo(),
			'RESPUESTA' => etiqueta(opcion),
			'LINK_CONFIRMAR' => liga
		};
		Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
		m.setToAddresses(new List<String>{ r.Correo__c });
		m.setSubject(PlantillaCorreo.llenar(ts[0].Subject, v, null, false));
		m.setHtmlBody(PlantillaCorreo.llenar(ts[0].HtmlValue, v, null, true));
		m.setPlainTextBody(v.get('SALUDO') + '\n\n' + (ingles
			? 'We received your answer to the ' + v.get('TITULO') + ' email: ' + v.get('RESPUESTA') + '.\nTo record it, open this link and click Confirm:\n'
			: 'Recibimos tu respuesta al correo de ' + v.get('TITULO') + ': ' + v.get('RESPUESTA') + '.\nPara registrarla, abre esta liga y da clic en Confirmar:\n')
			+ liga + '\n\n' + (ingles ? 'If you did not send this answer, ignore this email.' : 'Si tú no enviaste esta respuesta, ignora este correo.'));
		m.setSaveAsActivity(false);
		if (String.isNotBlank(campana.Remitente__c)) {
			for (OrgWideEmailAddress o : [SELECT Id FROM OrgWideEmailAddress WHERE Address = :campana.Remitente__c.trim() LIMIT 1]) {
				m.setOrgWideEmailAddressId(o.Id);
			}
		}
		try {
			Messaging.SendEmailResult res = Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ m }, false)[0];
			if (!res.isSuccess()) { System.debug(LoggingLevel.WARN, 'No se envió la confirmación de respuesta: ' + res.getErrors()[0].getMessage()); }
			return res.isSuccess();
		} catch (Exception e) {
			System.debug(LoggingLevel.WARN, 'No se envió la confirmación de respuesta: ' + e.getMessage());
			return false;
		}
	}

	private Boolean dominioPermitido(String c) {
		if (String.isBlank(campana.Dominios__c)) { return true; }
		String dominio = c.substringAfter('@');
		for (String d : campana.Dominios__c.toLowerCase().split('[,;\\s]+')) {
			String x = d.removeStart('@').trim();
			if (String.isNotBlank(x) && (dominio == x || dominio.endsWith('.' + x))) { return true; }
		}
		return false;
	}

	private String dominiosVisibles() {
		List<String> r = new List<String>();
		for (String d : campana.Dominios__c.toLowerCase().split('[,;\\s]+')) {
			if (String.isNotBlank(d)) { r.add('@' + d.removeStart('@').trim()); }
		}
		return String.join(r, ', ');
	}

	private String titulo() {
		if (campana == null) { return ''; }
		String t = ingles && String.isNotBlank(campana.Titulo_EN__c) ? campana.Titulo_EN__c : campana.Titulo_ES__c;
		return String.isBlank(t) ? campana.MasterLabel : t;
	}

	private static String agregar(String historial, Datetime cuando, String texto) {
		String linea = cuando.format('dd/MM/yyyy HH:mm', ZONA) + ' · ' + texto;
		return (String.isBlank(historial) ? linea : historial + '\n' + linea).right(5000);
	}

	// Cuenta del cliente de la campaña (por Id o nombre); null si no existe.
	private static Id cuenta(String cliente) {
		if (String.isBlank(cliente)) { return null; }
		String c = cliente.trim();
		List<Account> cs = Pattern.matches('001[A-Za-z0-9]{12}([A-Za-z0-9]{3})?', c)
			? [SELECT Id FROM Account WHERE Id = :c LIMIT 1] : [SELECT Id FROM Account WHERE Name = :c ORDER BY CreatedDate LIMIT 1];
		return cs.isEmpty() ? null : cs[0].Id;
	}

	// Liga de esta página: la del sitio desde el que se abrió (usuario invitado) o la del sitio Avanza Empresas.
	private static String ligaPagina() {
		String b = Site.getBaseSecureUrl();
		return String.isNotBlank(b) ? b.removeEnd('/') + '/' + PAGINA : ligaBase();
	}

	/**
	 * @creation date: 07/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Campaña de respuesta por su nombre API.
	 * @param c: nombre API (por ejemplo Derecho_Conversion_Luxoft).
	 * @return la campaña, o null si no existe.
	 */
	public static Campana_Respuesta__mdt campana(String c) {
		if (String.isBlank(c) || !FORMATO_CLAVE.matcher(c.trim()).matches()) { return null; }
		if (campanasPrueba != null) { return campanasPrueba.get(c.trim()); }
		return Campana_Respuesta__mdt.getInstance(c.trim());
	}

	private Respuesta_Correo__c buscar() {
		if (!FORMATO_CODIGO.matcher(codigo).matches()) { return null; }
		List<Respuesta_Correo__c> rs = [
			SELECT Id, Respuesta__c, Fecha_Respuesta__c, Historial__c, Nombre_Indicado__c, Contacto__r.FirstName, Contacto__r.Name
			FROM Respuesta_Correo__c WHERE Token__c = :codigo LIMIT 1
		];
		return rs.isEmpty() ? null : rs[0];
	}

	private void mostrar(String nuevoEstado, Respuesta_Correo__c r) {
		estado = nuevoEstado;
		String quien = '';
		if (r != null && r.Contacto__r != null) {
			quien = String.isNotBlank(r.Contacto__r.FirstName) ? r.Contacto__r.FirstName
				: RenovacionGmmContributoria.primerNombre(r.Contacto__r.Name);
			quien = RenovacionGmmContributoria.nombreVisible(quien);
		} else if (r != null && String.isNotBlank(r.Nombre_Indicado__c)) {
			quien = RenovacionGmmContributoria.nombreVisible(r.Nombre_Indicado__c.normalizeSpace().split(' ')[0]);
		}
		String saludo = String.isBlank(quien) ? '' : ', ' + quien;
		String elegida = etiqueta(opcion);
		String previa = '';
		if (r != null && estado == 'confirmar' && r.Respuesta__c != null) {
			String fecha = r.Fecha_Respuesta__c == null ? '' : r.Fecha_Respuesta__c.format('dd/MM/yyyy', ZONA);
			previa = ingles
				? 'You had already answered “' + etiqueta(r.Respuesta__c) + '”' + (fecha == '' ? '' : ' on ' + fecha) + '. If you confirm, we will update your answer.'
				: 'Ya nos habías respondido «' + etiqueta(r.Respuesta__c) + '»' + (fecha == '' ? '' : ' el ' + fecha) + '. Si confirmas, cambiamos tu respuesta.';
		}
		String tema = titulo();
		String contacto = campana != null && String.isNotBlank(campana.Remitente__c) ? campana.Remitente__c.trim() : '';
		String dominios = campana != null && String.isNotBlank(campana.Dominios__c) ? dominiosVisibles() : '';
		String dirigido = String.isBlank(correo) ? '' : correo;
		if (ingles) {
			t = new Map<String, String>{
				'titulo' => estado == 'invalida' ? 'This link is not valid'
					: estado == 'cerrada' ? 'We are no longer receiving answers'
					: estado == 'enviado' ? 'Check your email'
					: estado == 'gracias' ? 'Thank you' + saludo + '!' : 'Hi' + saludo,
				'texto' => estado == 'invalida'
					? 'Make sure you opened the full link from your email. If the problem continues, reply to the email you received.'
					: estado == 'cerrada' ? 'This answer period has ended.' + (contacto == '' ? '' : ' If you have questions, write to ' + contacto + '.')
					: estado == 'identificar' ? 'You chose: ' + elegida + (tema == '' ? '' : ' (' + tema + ')') + '. Enter your email and full name: we will send you an email so you can confirm your answer.'
					: estado == 'enviado' ? 'We sent ' + (dirigido == '' ? 'you an email' : 'an email to ' + dirigido) + ' with a button to confirm your answer. Your answer is recorded only after you confirm it.'
					: estado == 'gracias' ? 'We recorded your answer: ' + elegida + '.' : 'You chose: ' + elegida + '. Confirm your answer so we can record it.',
				'previa' => previa,
				'nota' => estado == 'gracias' ? 'If you change your mind, open the email again and choose the other option.'
					: estado == 'enviado' ? 'If you do not see it in a few minutes, check your junk or spam folder.'
					: estado == 'identificar' && dominios != '' ? 'Use your company email (' + dominios + ').' : '',
				'boton' => estado == 'identificar' ? 'Send' : 'Confirm',
				'etqCorreo' => 'Your email',
				'etqNombre' => 'Your full name',
				'pestana' => 'Your answer · Avanza Seguro'
			};
		} else {
			t = new Map<String, String>{
				'titulo' => estado == 'invalida' ? 'Esta liga no es válida'
					: estado == 'cerrada' ? 'Ya no recibimos respuestas'
					: estado == 'enviado' ? 'Revisa tu correo'
					: estado == 'gracias' ? '¡Gracias' + saludo + '!' : 'Hola' + saludo,
				'texto' => estado == 'invalida'
					? 'Revisa que la hayas abierto completa desde tu correo. Si el problema sigue, responde al correo que recibiste.'
					: estado == 'cerrada' ? 'El periodo para responder ya terminó.' + (contacto == '' ? '' : ' Si tienes dudas, escríbenos a ' + contacto + '.')
					: estado == 'identificar' ? 'Elegiste: ' + elegida + (tema == '' ? '' : ' (' + tema + ')') + '. Escribe tu correo y tu nombre completo: te enviaremos un correo para que confirmes tu respuesta.'
					: estado == 'enviado' ? 'Te enviamos un correo' + (dirigido == '' ? '' : ' a ' + dirigido) + ' con un botón para confirmar tu respuesta. Tu respuesta queda registrada solo cuando la confirmas.'
					: estado == 'gracias' ? 'Registramos tu respuesta: ' + elegida + '.' : 'Elegiste: ' + elegida + '. Confirma tu respuesta para que la registremos.',
				'previa' => previa,
				'nota' => estado == 'gracias' ? 'Si cambias de opinión, abre de nuevo el correo y elige la otra opción.'
					: estado == 'enviado' ? 'Si no lo ves en unos minutos, revisa tu carpeta de correo no deseado.'
					: estado == 'identificar' && dominios != '' ? 'Usa tu correo de la empresa (' + dominios + ').' : '',
				'boton' => estado == 'identificar' ? 'Enviar' : 'Confirmar',
				'etqCorreo' => 'Tu correo',
				'etqNombre' => 'Tu nombre completo',
				'pestana' => 'Tu respuesta · Avanza Seguro'
			};
		}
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
