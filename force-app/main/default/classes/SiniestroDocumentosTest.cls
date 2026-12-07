/**
 * @creation date: 01/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de SiniestroDocumentos: lectura de los documentos con la IA (en pruebas no se llama al
 *               modelo), limpieza de su respuesta y archivos adjuntos al siniestro, a su solicitud de pago y al
 *               documento de su tipo en la lista de documentos de FSC (si quien corre las pruebas tiene la licencia).
 */
@isTest
private class SiniestroDocumentosTest {

	private static final Datetime INICIO = Datetime.newInstanceGmt(2026, 1, 1, 12, 0, 0);

	/**
	 * @creation date: 01/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Póliza de Gastos médicos con un asegurado.
	 * @return void
	 */
	@testSetup
	static void setup() {
		Account empresa = new Account(Name = 'Empresa Documentos Siniestro');
		insert empresa;
		InsurancePolicy pol = new InsurancePolicy(Name = 'GMM-DOCS-1', NameInsuredId = empresa.Id, Status = 'Inicial', PremiumAmount = 1000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = INICIO, ExpirationDate = INICIO.addYears(1));
		pol.put('Ramo__c', 'Gastos medicos');
		pol.put('Moneda__c', 'MXN');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;
		insert new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, ParticipantName = 'ASEGURADO DOCUMENTOS', ParticipantCode = '300',
			Role = InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()[0].getValue(), IsActiveParticipant = true);
	}

	// Siniestro con su primera solicitud de pago (y, con licencia, el primer tipo de documento entregado).
	static Map<String, Object> siniestro(List<Id> tipos) {
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'GMM-DOCS-1'];
		Id asegurado = [SELECT Id FROM InsurancePolicyParticipant WHERE ParticipantName = 'ASEGURADO DOCUMENTOS'].Id;
		return SiniestrosController.crearSiniestro(JSON.serialize(new Map<String, Object>{
			'policyId' => pol.Id, 'participanteId' => asegurado, 'ramo' => 'Gastos médicos mayores', 'causa' => 'Enfermedad',
			'tipo' => 'Reembolso', 'fecha' => '2026-03-10',
			'solicitud' => new Map<String, Object>{ 'monto' => 2500, 'documentos' => tipos }
		}));
	}

	/**
	 * @creation date: 01/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Sin texto avisa; con texto regresa el JSON de la IA (en pruebas, vacío); la respuesta se limpia de
	 *               fences y de texto alrededor.
	 * @return void
	 */
	@isTest
	static void testLeerDocumentos() {
		String error;
		try { SiniestroDocumentos.leerDocumentos(' '); } catch (AuraHandledException e) { error = e.getMessage(); }
		System.assert(error != null && error.contains('texto'), error);
		System.assertEquals('{}', SiniestroDocumentos.leerDocumentos('=== ARCHIVO: informe.pdf ===\nDiagnóstico: apendicitis'));
		// La respuesta de la IA se limpia de fences y de texto alrededor.
		SiniestroDocumentos.respuestaPrueba = 'Aquí está:\n```json\n{"tipo":"Reembolso"}\n```';
		System.assertEquals('{"tipo":"Reembolso"}', SiniestroDocumentos.leerDocumentos('texto'));
		// Sin respuesta avisa.
		SiniestroDocumentos.respuestaPrueba = '';
		error = null;
		try { SiniestroDocumentos.leerDocumentos('texto'); } catch (AuraHandledException e) { error = e.getMessage(); }
		System.assert(error != null && error.contains('no devolvió'), error);
		System.assertEquals('{}', SiniestroDocumentos.limpiarJson('sin datos'));
		System.assertEquals('{}', SiniestroDocumentos.limpiarJson(null));
		// La llamada al modelo: en pruebas puede no estar disponible; solo se comprueba que no rompa la prueba.
		try { SiniestroDocumentos.generar('Diagnóstico: apendicitis'); } catch (Exception e) { System.debug('Sin modelo en pruebas: ' + e.getMessage()); }
	}

	/**
	 * @creation date: 01/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Un archivo se adjunta al siniestro, a su solicitud y (con licencia) al documento de su tipo; uno sin
	 *               solicitud, solo al siniestro; errores de archivo vacío, de siniestro y de solicitud ajena.
	 * @return void
	 */
	@isTest
	static void testAdjuntarArchivo() {
		Boolean conLicencia = SiniestrosController.puedeRegistrarDocumentos();
		Id tipo = null;
		Id otroTipo = null;
		if (conLicencia) {
			List<Object> tipos = (List<Object>) SiniestrosController.tiposDocumento().get('tipos');
			tipo = (Id) ((Map<String, Object>) tipos[0]).get('value');
			otroTipo = (Id) ((Map<String, Object>) tipos[1]).get('value');
		}
		Test.startTest();
		Map<String, Object> r = siniestro(tipo == null ? new List<Id>() : new List<Id>{ tipo });
		Id claimId = (Id) r.get('claimId');
		Id solicitudId = (Id) r.get('solicitudId');
		String base64 = EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4 informe'));
		Id doc = SiniestroDocumentos.adjuntarArchivo(claimId, solicitudId, 'Informe médico.pdf', base64, tipo, null);
		Id soloSiniestro = SiniestroDocumentos.adjuntarArchivo(claimId, null, 'Foto.jpg', base64, null, null);
		// Un tipo que no se entregó con la solicitud: se adjunta al siniestro, a la solicitud y a un documento nuevo de ese tipo.
		Id sinItem = SiniestroDocumentos.adjuntarArchivo(claimId, solicitudId, 'Receta.pdf', base64, otroTipo, null);
		// Otro archivo del mismo tipo que el primero: FSC admite un archivo por documento, así que va en otro documento.
		Id segundo = SiniestroDocumentos.adjuntarArchivo(claimId, solicitudId, 'Informe médico 2.pdf', base64, tipo, null);
		List<String> errores = new List<String>();
		try { SiniestroDocumentos.adjuntarArchivo(claimId, solicitudId, 'vacio.pdf', '', null, null); } catch (AuraHandledException e) { errores.add(e.getMessage()); }
		try { SiniestroDocumentos.adjuntarArchivo(solicitudId, null, 'x.pdf', base64, null, null); } catch (Exception e) { errores.add(e.getMessage()); }
		Map<String, Object> otro = siniestro(new List<Id>());
		try { SiniestroDocumentos.adjuntarArchivo((Id) otro.get('claimId'), solicitudId, 'x.pdf', base64, null, null); } catch (AuraHandledException e) { errores.add(e.getMessage()); }
		Test.stopTest();

		Set<Id> destinos = new Set<Id>();
		for (ContentDocumentLink l : [SELECT LinkedEntityId FROM ContentDocumentLink WHERE ContentDocumentId = :doc]) { destinos.add(l.LinkedEntityId); }
		System.assert(destinos.contains(claimId), 'Adjunto al siniestro');
		System.assert(destinos.contains(solicitudId), 'Adjunto a la solicitud');
		System.assertEquals('Informe médico', [SELECT Title FROM ContentDocument WHERE Id = :doc].Title);
		if (conLicencia) {
			Id item = (Id) Database.query('SELECT Id FROM DocumentChecklistItem WHERE Solicitud_de_Pago__c = :solicitudId ORDER BY CreatedDate LIMIT 1')[0].get('Id');
			System.assert(destinos.contains(item), 'Adjunto al documento de su tipo en la lista de documentos');
			List<SObject> delTipo = Database.query('SELECT Id, (SELECT ContentDocumentId FROM ContentDocumentLinks) FROM DocumentChecklistItem'
				+ ' WHERE Solicitud_de_Pago__c = :solicitudId AND DocumentTypeId = :tipo');
			System.assertEquals(2, delTipo.size(), 'Un documento por archivo');
			for (SObject x : delTipo) { System.assertEquals(1, x.getSObjects('ContentDocumentLinks').size()); }
			System.assertEquals(1, Database.countQuery('SELECT COUNT() FROM DocumentChecklistItem WHERE Solicitud_de_Pago__c = :solicitudId'
				+ ' AND DocumentTypeId = :otroTipo'), 'El tipo que no se había entregado');
		}
		System.assertEquals(2, [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :segundo AND LinkedEntityId IN (:claimId, :solicitudId)]);
		System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :soloSiniestro AND LinkedEntityId = :claimId]);
		System.assertEquals(0, [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :soloSiniestro AND LinkedEntityId = :solicitudId]);
		System.assertEquals(2, [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :sinItem
			AND LinkedEntityId IN (:claimId, :solicitudId)], 'Siniestro y solicitud');
		System.assertEquals(3, errores.size(), String.valueOf(errores));
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Una factura guarda su folio fiscal y, si se vuelve a subir, se reconoce en qué siniestro ya está; una
	 *               carta de autorización queda marcada como tal (si hay licencia para darle tipo).
	 * @return void
	 */
	@isTest
	static void testFacturaRepetidaYCarta() {
		String uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeee0001';
		String base64 = EncodingUtil.base64Encode(Blob.valueOf('<cfdi:Comprobante Total="10"/>'));
		Test.startTest();
		Map<String, Object> r = siniestro(new List<Id>());
		Id claimId = (Id) r.get('claimId');
		System.assert(SiniestroDocumentos.facturasRegistradas(new List<String>{ uuid }).isEmpty(), 'Aún no está');
		Id doc = SiniestroDocumentos.adjuntarArchivo(claimId, (Id) r.get('solicitudId'), 'Factura.xml', base64, null, uuid);
		Map<String, List<String>> ya = SiniestroDocumentos.facturasRegistradas(new List<String>{ uuid, 'no es un folio', null });
		Id cartaTipo = null;
		if (SiniestrosController.puedeRegistrarDocumentos()) {
			cartaTipo = (Id) Database.query('SELECT Id FROM DocumentType WHERE DeveloperName = \'Siniestro_Carta_de_autorizacion\'')[0].get('Id');
		}
		Id carta = SiniestroDocumentos.adjuntarArchivo(claimId, (Id) r.get('solicitudId'), 'Carta.pdf', base64, cartaTipo, null);
		Test.stopTest();
		String folio = [SELECT Name FROM Claim WHERE Id = :claimId].Name;
		System.assertEquals(new List<String>{ folio }, ya.get(uuid.toUpperCase()), 'Se reconoce dónde ya está');
		System.assertEquals(1, ya.size());
		System.assertEquals(uuid.toUpperCase(), [SELECT Factura_UUID__c FROM ContentVersion WHERE ContentDocumentId = :doc].Factura_UUID__c);
		System.assertEquals(cartaTipo != null, [SELECT Carta_Autorizacion__c FROM ContentVersion WHERE ContentDocumentId = :carta].Carta_Autorizacion__c);
		System.assertEquals(null, SiniestroDocumentos.normalUuid('123'));
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Ficha del siniestro: sus datos, solicitudes y archivos; marcar una carta; actualizar el siniestro y
	 *               su solicitud con lo aceptado de los documentos; errores de formato, de CLABE y de solicitud ajena.
	 * @return void
	 */
	@isTest
	static void testFichaDelSiniestro() {
		Test.startTest();
		Map<String, Object> r = siniestro(new List<Id>());
		Id claimId = (Id) r.get('claimId');
		Id solicitudId = (Id) r.get('solicitudId');
		Id doc = SiniestroDocumentos.adjuntarArchivo(claimId, solicitudId, 'Informe.pdf', EncodingUtil.base64Encode(Blob.valueOf('x')), null, null);
		SiniestroDocumentos.marcarCarta(doc, true);
		SiniestroDocumentos.actualizarSiniestro(claimId, solicitudId, JSON.serialize(new Map<String, Object>{
			'diagnostico' => 'Apendicitis', 'fecha' => '2026-03-12', 'fechaAtencion' => '2026-03-13', 'hospital' => 'Hospital Prueba',
			'numeroSiniestro' => 'S-1', 'referencia' => 'PB01', 'clabe' => '0321 8000 0118 3597 19', 'fechaRecepcion' => '2026-03-20' }));
		Map<String, Object> ficha = SiniestroDocumentos.documentosDeSiniestro(claimId);
		List<String> errores = new List<String>();
		for (String malo : new List<String>{ 'no es json', JSON.serialize(new Map<String, Object>{ 'clabe' => '032180000118359710' }) }) {
			try { SiniestroDocumentos.actualizarSiniestro(claimId, solicitudId, malo); } catch (AuraHandledException e) { errores.add(e.getMessage()); }
		}
		Map<String, Object> otro = siniestro(new List<Id>());
		try {
			SiniestroDocumentos.actualizarSiniestro(claimId, (Id) otro.get('solicitudId'), JSON.serialize(new Map<String, Object>{ 'referencia' => 'X' }));
		} catch (AuraHandledException e) { errores.add(e.getMessage()); }
		try { SiniestroDocumentos.marcarCarta(claimId, true); } catch (AuraHandledException e) { errores.add(e.getMessage()); }
		Test.stopTest();
		Claim c = [SELECT ClaimReason, LossDate, VisitSite, SourceSystemIdentifier FROM Claim WHERE Id = :claimId];
		System.assertEquals('Apendicitis', c.ClaimReason);
		System.assertEquals(Date.newInstance(2026, 3, 12), c.LossDate.dateGmt());
		System.assertEquals('Hospital Prueba', c.VisitSite);
		System.assertEquals('S-1', c.SourceSystemIdentifier);
		PaymentRequest pr = [SELECT ReferenceNumber, Clabe__c, ReceivedDate FROM PaymentRequest WHERE Id = :solicitudId];
		System.assertEquals('PB01', pr.ReferenceNumber);
		System.assertEquals('032180000118359719', pr.Clabe__c);
		System.assertEquals(Date.newInstance(2026, 3, 20), pr.ReceivedDate.dateGmt());
		System.assertEquals('personas', ficha.get('familia'));
		List<Object> archivos = (List<Object>) ficha.get('archivos');
		System.assertEquals(1, archivos.size());
		System.assertEquals(true, ((Map<String, Object>) archivos[0]).get('carta'), 'Marcada como carta');
		System.assertEquals(1, ((List<Object>) ficha.get('solicitudes')).size());
		System.assertEquals(4, errores.size(), String.valueOf(errores));
		String error;
		try { SiniestroDocumentos.documentosDeSiniestro(solicitudId); } catch (AuraHandledException e) { error = e.getMessage(); }
		System.assertNotEquals(null, error);
	}
}
