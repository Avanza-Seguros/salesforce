/**
 * @creation date: 01/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Documentos de Nuevo siniestro (c-documentos-siniestro): la IA lee el texto de los documentos que se
 *               suben (informe médico, aviso de accidente, facturas, estudios…; el texto lo saca el navegador: pdf.js y
 *               las facturas XML) con la plantilla Extractor_Siniestro y regresa los datos para llenar la captura. Al
 *               registrar el siniestro, cada archivo se adjunta al siniestro, a su solicitud de pago y a un documento de
 *               su tipo en la lista de documentos de FSC (DocumentChecklistItem, si se tiene la licencia Document
 *               Checklist; un archivo por documento, como lo exige FSC).
 */
public with sharing class SiniestroDocumentos {

	private static final String PROMPT = 'Extractor_Siniestro';
	private static final String PROMPT_INPUT = 'Input:TextoDocumentos';
	private static final Integer MAX_TEXTO = 60000;

	/**
	 * @creation date: 01/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Lee con la IA el texto de los documentos del siniestro.
	 * @param texto: texto de los documentos, cada uno precedido de «=== ARCHIVO: nombre ===»; al inicio, los valores
	 *               válidos (tipos de siniestro, causas y tipos de documento) para que la IA responda con ellos.
	 * @return JSON con los datos del siniestro (asegurado o bien, tipo, causa, fechas, diagnóstico, hospital o lugar,
	 *         número de siniestro, monto, referencia y el tipo de cada documento).
	 */
	@AuraEnabled(cacheable=false)
	public static String leerDocumentos(String texto) {
		if (String.isBlank(texto)) { throw CensoColectivoController.error('No se recibió texto de los documentos para leer.'); }
		String respuesta;
		try {
			// En pruebas no se llama al modelo: se usa la respuesta de prueba.
			respuesta = Test.isRunningTest() ? respuestaPrueba : generar(texto.length() > MAX_TEXTO ? texto.substring(0, MAX_TEXTO) : texto);
		} catch (Exception e) {
			throw CensoColectivoController.error('No se pudieron leer los documentos: ' + e.getMessage());
		}
		if (String.isBlank(respuesta)) { throw CensoColectivoController.error('La IA no devolvió datos de los documentos.'); }
		return limpiarJson(respuesta);
	}

	// Respuesta de la IA en las pruebas.
	@TestVisible
	private static String respuestaPrueba = '{}';

	// Texto que regresa la plantilla Extractor_Siniestro (null si no regresa nada).
	@TestVisible
	private static String generar(String texto) {
		ConnectApi.WrappedValue valor = new ConnectApi.WrappedValue();
		valor.value = texto;
		ConnectApi.EinsteinPromptTemplateGenerationsInput entrada = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
		entrada.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
		entrada.additionalConfig.applicationName = 'PromptBuilderPreview';
		entrada.isPreview = false;
		entrada.inputParams = new Map<String, ConnectApi.WrappedValue>{ PROMPT_INPUT => valor };
		ConnectApi.EinsteinPromptTemplateGenerationsRepresentation gen = ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(PROMPT, entrada);
		return gen == null || gen.generations == null || gen.generations.isEmpty() ? null : gen.generations[0].text;
	}

	/**
	 * @creation date: 01/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Adjunta un archivo al siniestro y, si se registró, a su solicitud de pago y al documento de su tipo
	 *               en la lista de documentos de FSC de esa solicitud.
	 * @param claimId: siniestro.
	 * @param solicitudId: solicitud de pago del siniestro (opcional).
	 * @param nombre: nombre del archivo.
	 * @param base64: contenido del archivo en Base64.
	 * @param tipoDocumentoId: tipo de documento (DocumentType) del archivo (opcional).
	 * @return Id del ContentDocument.
	 */
	@AuraEnabled(cacheable=false)
	public static Id adjuntarArchivo(Id claimId, Id solicitudId, String nombre, String base64, Id tipoDocumentoId, String uuidFactura) {
		if (String.isBlank(base64) || String.isBlank(nombre)) { throw CensoColectivoController.error('El archivo está vacío.'); }
		if ([SELECT COUNT() FROM Claim WHERE Id = :claimId] == 0) { throw CensoColectivoController.error('No tienes acceso al siniestro.'); }
		if (solicitudId != null && [SELECT COUNT() FROM PaymentRequest WHERE Id = :solicitudId AND ClaimId = :claimId] == 0) {
			throw CensoColectivoController.error('La solicitud de pago no es de este siniestro.');
		}
		String titulo = nombre.contains('.') ? nombre.substringBeforeLast('.') : nombre;
		// Factura: su folio fiscal, para reconocerla si se vuelve a subir. Carta de autorización: marcada como tal, para
		// que salga en «Cartas de Autorización» y se adjunte a los avisos al cliente.
		ContentVersion cv = new ContentVersion(Title = titulo.left(255), PathOnClient = nombre, VersionData = EncodingUtil.base64Decode(base64),
			FirstPublishLocationId = claimId, Factura_UUID__c = normalUuid(uuidFactura), Carta_Autorizacion__c = esCarta(tipoDocumentoId));
		insert cv;
		Id documentoId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
		if (solicitudId != null) {
			insert vinculo(documentoId, solicitudId);
			// En la lista de documentos: si algo falla ahí, el archivo queda igual en el siniestro y en la solicitud.
			Savepoint sp = Database.setSavepoint();
			try {
				Id item = documentoDeLaLista(claimId, solicitudId, tipoDocumentoId);
				if (item != null) { insert vinculo(documentoId, item); }
			} catch (Exception e) {
				Database.rollback(sp);
			}
		}
		return documentoId;
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Facturas que ya se subieron a algún siniestro, por su folio fiscal (en todos los siniestros, aunque
	 *               el usuario no los vea: una factura no se reclama dos veces).
	 * @param uuids: folios fiscales.
	 * @return por folio fiscal (en mayúsculas), los folios de los siniestros donde ya está.
	 */
	@AuraEnabled(cacheable=false)
	public static Map<String, List<String>> facturasRegistradas(List<String> uuids) {
		Set<String> buscados = new Set<String>();
		for (String u : uuids == null ? new List<String>() : uuids) {
			String n = normalUuid(u);
			if (n != null) { buscados.add(n); }
		}
		return buscados.isEmpty() ? new Map<String, List<String>>() : new Consulta().registradas(buscados);
	}

	// Sin sharing: la factura puede estar en un siniestro que el usuario no ve.
	private without sharing class Consulta {
		Map<String, List<String>> registradas(Set<String> uuids) {
			Map<Id, String> uuidPorDocumento = new Map<Id, String>();
			for (ContentVersion v : [SELECT ContentDocumentId, Factura_UUID__c FROM ContentVersion WHERE Factura_UUID__c IN :uuids AND IsLatest = true]) {
				uuidPorDocumento.put(v.ContentDocumentId, v.Factura_UUID__c.toUpperCase());
			}
			Map<Id, Set<String>> uuidsPorSiniestro = new Map<Id, Set<String>>();
			if (!uuidPorDocumento.isEmpty()) {
				for (ContentDocumentLink l : [SELECT ContentDocumentId, LinkedEntityId FROM ContentDocumentLink WHERE ContentDocumentId IN :uuidPorDocumento.keySet()]) {
					if (l.LinkedEntityId.getSObjectType() != Claim.SObjectType) { continue; }
					if (!uuidsPorSiniestro.containsKey(l.LinkedEntityId)) { uuidsPorSiniestro.put(l.LinkedEntityId, new Set<String>()); }
					uuidsPorSiniestro.get(l.LinkedEntityId).add(uuidPorDocumento.get(l.ContentDocumentId));
				}
			}
			Map<String, List<String>> res = new Map<String, List<String>>();
			if (uuidsPorSiniestro.isEmpty()) { return res; }
			for (Claim c : [SELECT Id, Name FROM Claim WHERE Id IN :uuidsPorSiniestro.keySet() ORDER BY Name]) {
				for (String u : uuidsPorSiniestro.get(c.Id)) {
					if (!res.containsKey(u)) { res.put(u, new List<String>()); }
					res.get(u).add(c.Name);
				}
			}
			return res;
		}
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Documentos de la ficha del siniestro (c-documentos-siniestro-registro): datos actuales del siniestro
	 *               y de sus solicitudes de pago (para proponer qué actualizar con lo que lea la IA) y sus archivos (del
	 *               siniestro, de sus solicitudes y de su lista de documentos), con su tipo y si son carta de autorización.
	 * @param claimId: siniestro.
	 * @return familia, recordTypeId, siniestro, solicitudes y archivos.
	 */
	@AuraEnabled(cacheable=false)
	public static Map<String, Object> documentosDeSiniestro(Id claimId) {
		List<Claim> l = [
			SELECT Id, Name, RecordTypeId, RecordType.DeveloperName, IsClosed, LossType, ClaimReasonType, LossDate, VisitDate, ClaimReason, VisitSite,
				IncidentSiteStreet, SourceSystemIdentifier, Summary, PolicyNumber.Name
			FROM Claim WHERE Id = :claimId LIMIT 1
		];
		if (l.isEmpty()) { throw CensoColectivoController.error('No tienes acceso al siniestro.'); }
		Claim c = l[0];
		String rt = c.RecordType.DeveloperName;
		String familia = rt == 'Autos' ? SiniestrosController.AUTOS : (rt == 'Danos' ? SiniestrosController.DANOS : SiniestrosController.PERSONAS);
		List<Map<String, Object>> solicitudes = new List<Map<String, Object>>();
		Set<Id> destinos = new Set<Id>{ claimId };
		for (PaymentRequest r : [
			SELECT Id, Name, Status, ReceivedDate, ReferenceNumber, Clabe__c, TotalRequestedAmount FROM PaymentRequest WHERE ClaimId = :claimId ORDER BY Name
		]) {
			destinos.add(r.Id);
			solicitudes.add(new Map<String, Object>{ 'id' => r.Id, 'nombre' => r.Name, 'estatus' => r.Status, 'recibida' => r.ReceivedDate,
				'referencia' => r.ReferenceNumber, 'clabe' => r.Clabe__c, 'reclamado' => r.TotalRequestedAmount });
		}
		// Tipo de cada archivo: el del documento de la lista al que está ligado (si hay licencia).
		Map<Id, String> tipoPorArchivo = new Map<Id, String>();
		if (SiniestrosController.puedeRegistrarDocumentos()) {
			Map<Id, String> nombrePorItem = new Map<Id, String>();
			for (SObject x : Database.query('SELECT Id, Name FROM DocumentChecklistItem WHERE ParentRecordId = :claimId')) {
				nombrePorItem.put(x.Id, (String) x.get('Name'));
			}
			if (!nombrePorItem.isEmpty()) {
				for (ContentDocumentLink k : [SELECT ContentDocumentId, LinkedEntityId FROM ContentDocumentLink WHERE LinkedEntityId IN :nombrePorItem.keySet()]) {
					tipoPorArchivo.put(k.ContentDocumentId, nombrePorItem.get(k.LinkedEntityId));
				}
			}
		}
		Set<Id> docs = new Set<Id>();
		for (ContentDocumentLink k : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId IN :destinos]) { docs.add(k.ContentDocumentId); }
		List<Map<String, Object>> archivos = new List<Map<String, Object>>();
		if (!docs.isEmpty()) {
			for (ContentVersion v : [
				SELECT ContentDocumentId, Title, FileExtension, ContentSize, ContentModifiedDate, ContentModifiedBy.Name, Carta_Autorizacion__c, Factura_UUID__c
				FROM ContentVersion WHERE ContentDocumentId IN :docs AND IsLatest = true ORDER BY ContentModifiedDate DESC
			]) {
				archivos.add(new Map<String, Object>{ 'id' => v.ContentDocumentId, 'titulo' => v.Title, 'extension' => v.FileExtension,
					'tamano' => v.ContentSize, 'fecha' => v.ContentModifiedDate, 'por' => v.ContentModifiedBy == null ? null : v.ContentModifiedBy.Name,
					'carta' => v.Carta_Autorizacion__c == true, 'uuid' => v.Factura_UUID__c, 'tipo' => tipoPorArchivo.get(v.ContentDocumentId) });
			}
		}
		Map<String, Object> siniestro = new Map<String, Object>{
			'id' => c.Id, 'folio' => c.Name, 'cerrado' => c.IsClosed, 'poliza' => c.PolicyNumber == null ? null : c.PolicyNumber.Name,
			'tipo' => c.LossType, 'causa' => c.ClaimReasonType, 'fecha' => c.LossDate == null ? null : c.LossDate.dateGmt(),
			'fechaAtencion' => c.VisitDate == null ? null : c.VisitDate.dateGmt(), 'diagnostico' => c.ClaimReason, 'hospital' => c.VisitSite,
			'lugar' => c.IncidentSiteStreet, 'numeroSiniestro' => c.SourceSystemIdentifier, 'observaciones' => c.Summary
		};
		return new Map<String, Object>{ 'familia' => familia, 'recordTypeId' => c.RecordTypeId, 'siniestro' => siniestro,
			'solicitudes' => solicitudes, 'archivos' => archivos };
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Marca o desmarca un archivo como carta de autorización (se adjunta a los avisos al cliente).
	 * @param contentDocumentId: archivo.
	 * @param carta: true para marcarlo.
	 * @return void
	 */
	@AuraEnabled(cacheable=false)
	public static void marcarCarta(Id contentDocumentId, Boolean carta) {
		List<ContentVersion> v = [SELECT Id FROM ContentVersion WHERE ContentDocumentId = :contentDocumentId AND IsLatest = true LIMIT 1];
		if (v.isEmpty()) { throw CensoColectivoController.error('No tienes acceso al archivo.'); }
		update new ContentVersion(Id = v[0].Id, Carta_Autorizacion__c = carta == true);
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Actualiza el siniestro y una de sus solicitudes con los datos que el ejecutivo aceptó de los
	 *               documentos. Solo los campos conocidos; lo que no viene no se toca.
	 * @param claimId: siniestro.
	 * @param solicitudId: solicitud de pago a actualizar (opcional).
	 * @param cambiosJson: { tipo, causa, fecha, fechaAtencion, diagnostico, hospital, lugar, numeroSiniestro, observaciones,
	 *                     referencia, clabe, fechaRecepcion } (los que se actualizan).
	 * @return void
	 */
	@AuraEnabled(cacheable=false)
	public static void actualizarSiniestro(Id claimId, Id solicitudId, String cambiosJson) {
		Map<String, Object> m;
		try {
			m = (Map<String, Object>) JSON.deserializeUntyped(cambiosJson);
		} catch (Exception e) {
			throw CensoColectivoController.error('Los cambios no tienen un formato válido.');
		}
		if ([SELECT COUNT() FROM Claim WHERE Id = :claimId] == 0) { throw CensoColectivoController.error('No tienes acceso al siniestro.'); }
		Claim c = new Claim(Id = claimId);
		Boolean cambiaSiniestro = false;
		Map<String, String> textos = new Map<String, String>{ 'tipo' => 'LossType', 'causa' => 'ClaimReasonType', 'diagnostico' => 'ClaimReason',
			'hospital' => 'VisitSite', 'lugar' => 'IncidentSiteStreet', 'numeroSiniestro' => 'SourceSystemIdentifier', 'observaciones' => 'Summary' };
		Map<String, Integer> largos = new Map<String, Integer>{ 'ClaimReason' => 255, 'IncidentSiteStreet' => 255, 'SourceSystemIdentifier' => 255 };
		for (String k : textos.keySet()) {
			if (!m.containsKey(k)) { continue; }
			String campo = textos.get(k);
			String v = m.get(k) == null ? null : String.valueOf(m.get(k)).trim();
			c.put(campo, largos.containsKey(campo) && v != null ? v.left(largos.get(campo)) : v);
			cambiaSiniestro = true;
		}
		for (String k : new List<String>{ 'fecha', 'fechaAtencion' }) {
			if (!m.containsKey(k)) { continue; }
			c.put(k == 'fecha' ? 'LossDate' : 'VisitDate', mediodia((String) m.get(k)));
			cambiaSiniestro = true;
		}
		PaymentRequest r = null;
		if (solicitudId != null && (m.containsKey('referencia') || m.containsKey('clabe') || m.containsKey('fechaRecepcion'))) {
			if ([SELECT COUNT() FROM PaymentRequest WHERE Id = :solicitudId AND ClaimId = :claimId] == 0) {
				throw CensoColectivoController.error('La solicitud de pago no es de este siniestro.');
			}
			r = new PaymentRequest(Id = solicitudId);
			if (m.containsKey('referencia')) { r.ReferenceNumber = m.get('referencia') == null ? null : String.valueOf(m.get('referencia')).left(255); }
			if (m.containsKey('fechaRecepcion') && m.get('fechaRecepcion') != null) { r.ReceivedDate = mediodia((String) m.get('fechaRecepcion')); }
			if (m.containsKey('clabe')) {
				String clabe = m.get('clabe') == null ? null : String.valueOf(m.get('clabe')).replaceAll('[^0-9]', '');
				if (String.isNotBlank(clabe) && !SiniestrosController.clabeValida(clabe)) {
					throw CensoColectivoController.error('La CLABE ' + clabe + ' no es válida: revisa sus 18 dígitos.');
				}
				r.Clabe__c = String.isBlank(clabe) ? null : clabe;
			}
		}
		Savepoint sp = Database.setSavepoint();
		try {
			if (cambiaSiniestro) { update c; }
			if (r != null) { update r; }
		} catch (Exception e) {
			Database.rollback(sp);
			throw CensoColectivoController.error('No se actualizó el siniestro: ' + (e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage()));
		}
	}

	// Fecha AAAA-MM-DD a mediodía (para que no cambie de día por la zona horaria); null si viene vacía.
	private static Datetime mediodia(String fecha) {
		if (String.isBlank(fecha)) { return null; }
		Date d = Date.valueOf(fecha);
		return Datetime.newInstanceGmt(d.year(), d.month(), d.day(), 12, 0, 0);
	}

	// Folio fiscal en mayúsculas (null si no tiene la forma de un UUID).
	@TestVisible
	private static String normalUuid(String u) {
		String n = u == null ? '' : u.trim().toUpperCase();
		return Pattern.matches('[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}', n) ? n : null;
	}

	// El tipo de documento es carta de autorización.
	private static Boolean esCarta(Id tipoDocumentoId) {
		if (tipoDocumentoId == null || !SiniestrosController.puedeRegistrarDocumentos()) { return false; }
		List<SObject> t = Database.query('SELECT DeveloperName FROM DocumentType WHERE Id = :tipoDocumentoId');
		return !t.isEmpty() && t[0].get('DeveloperName') == 'Siniestro_Carta_de_autorizacion';
	}

	private static ContentDocumentLink vinculo(Id documentoId, Id destino) {
		return new ContentDocumentLink(ContentDocumentId = documentoId, LinkedEntityId = destino, ShareType = 'I', Visibility = 'InternalUsers');
	}

	// Documento de la lista de FSC de la solicitud para un archivo de ese tipo: el primero de ese tipo que aún no tiene
	// archivo o, si todos lo tienen (FSC admite un archivo por documento: dos facturas son dos documentos), uno nuevo
	// de ese tipo. Null si no hay licencia o el archivo no tiene tipo.
	private static Id documentoDeLaLista(Id claimId, Id solicitudId, Id tipoDocumentoId) {
		if (tipoDocumentoId == null || !SiniestrosController.puedeRegistrarDocumentos()) { return null; }
		for (SObject x : Database.query('SELECT Id, (SELECT Id FROM ContentDocumentLinks LIMIT 1) FROM DocumentChecklistItem'
			+ ' WHERE Solicitud_de_Pago__c = :solicitudId AND DocumentTypeId = :tipoDocumentoId ORDER BY CreatedDate')) {
			if (x.getSObjects('ContentDocumentLinks') == null || x.getSObjects('ContentDocumentLinks').isEmpty()) { return x.Id; }
		}
		List<SObject> tipos = Database.query('SELECT MasterLabel FROM DocumentType WHERE Id = :tipoDocumentoId');
		if (tipos.isEmpty()) { return null; }
		SObject item = Schema.getGlobalDescribe().get('DocumentChecklistItem').newSObject();
		item.put('Name', ((String) tipos[0].get('MasterLabel')).left(255));
		item.put('DocumentTypeId', tipoDocumentoId);
		item.put('ParentRecordId', claimId);
		item.put('Solicitud_de_Pago__c', solicitudId);
		Id titularId = [SELECT Titular__c FROM Claim WHERE Id = :claimId].Titular__c;
		if (titularId != null) { item.put('WhoId', titularId); }
		insert item;
		return item.Id;
	}

	// Respuesta de la IA sin fences de Markdown: del primer «{» al último «}».
	@TestVisible
	private static String limpiarJson(String raw) {
		if (String.isBlank(raw)) { return '{}'; }
		String p = raw.trim();
		Integer ini = p.indexOf('{');
		Integer fin = p.lastIndexOf('}');
		return (ini >= 0 && fin > ini) ? JsonIa.repararTextos(p.substring(ini, fin + 1)) : '{}';
	}
}
