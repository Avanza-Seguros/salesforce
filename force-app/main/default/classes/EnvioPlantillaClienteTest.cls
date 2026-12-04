/**
 *   @name: EnvioPlantillaClienteTest
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de EnvioPlantillaCliente y EnvioPlantillaClienteBatch: a quién se envía (titulares vigentes de
 *                 las pólizas del cliente y de sus filiales, una vez por dirección, sin correos genéricos), los
 *                 marcadores, las ligas de respuesta y la tarea con el resumen.
 */
@isTest
private class EnvioPlantillaClienteTest {

	private static final String PLANTILLA = 'Prueba_EnvioPlantillaCliente_Test';
	private static final String PLANTILLA_RESPUESTA = 'Prueba_EnvioPlantillaCliente_Resp_Test';

	@testSetup
	static void datos() {
		System.runAs(new User(Id = UserInfo.getUserId())) {
			insert new EmailTemplate(Name = 'Prueba envío cliente', DeveloperName = PLANTILLA, TemplateType = 'text',
				FolderId = UserInfo.getUserId(), Subject = '{{NOMBRE}}, aviso', Body = 'Hola, {{NOMBRE_ASEGURADO}} ({{POLIZA}})', IsActive = true);
			insert new EmailTemplate(Name = 'Prueba envío con respuesta', DeveloperName = PLANTILLA_RESPUESTA, TemplateType = 'text',
				FolderId = UserInfo.getUserId(), Subject = '{{NOMBRE}}, elige', IsActive = true,
				Body = 'Contrata: {{LINK_RESPUESTA_CONTRATAR}} Cancela: {{LINK_RESPUESTA_CANCELAR}}');
		}
		Account padre = new Account(Name = 'Cliente Carta Test');
		insert padre;
		Account filial = new Account(Name = 'Filial Carta Test', ParentId = padre.Id);
		Account otra = new Account(Name = 'Otra Empresa Test');
		insert new List<Account>{ filial, otra };
		List<Contact> cs = new List<Contact>{
			new Contact(FirstName = 'ANA', LastName = 'LÓPEZ RUIZ', Email = 'ana@test.com'),
			new Contact(FirstName = 'Ana', LastName = 'López Ruiz', Email = 'ANA@test.com'),
			new Contact(FirstName = 'Luis', LastName = 'Pérez', Email = 'xxx@gmail.com'),
			new Contact(FirstName = 'Rosa', LastName = 'Díaz', Email = 'rosa@test.com'),
			new Contact(FirstName = 'Pedro', LastName = 'Gómez', Email = 'pedro@test.com')
		};
		insert cs;
		InsurancePolicy pol = poliza('POL-CARTA-1', filial.Id);
		InsurancePolicy ajena = poliza('POL-CARTA-2', otra.Id);
		insert new List<InsurancePolicy>{ pol, ajena };
		String rol = CensoColectivoController.valorPicklist(InsurancePolicyParticipant.Role.getDescribe(), new List<String>{ 'Asegurado', 'Insured' });
		List<InsurancePolicyParticipant> ps = new List<InsurancePolicyParticipant>{
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rol, PrimaryParticipantContactId = cs[0].Id, ParticipantCode = '1',
				IsActiveParticipant = true),
			// La misma dirección en otro contacto: un solo correo.
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rol, PrimaryParticipantContactId = cs[1].Id, ParticipantCode = '2',
				IsActiveParticipant = true),
			// Correo genérico: no se envía.
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rol, PrimaryParticipantContactId = cs[2].Id, ParticipantCode = '3',
				IsActiveParticipant = true),
			// Dado de baja: no se envía.
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rol, PrimaryParticipantContactId = cs[3].Id, ParticipantCode = '4',
				IsActiveParticipant = false),
			// Póliza de otro cliente: no se envía.
			new InsurancePolicyParticipant(InsurancePolicyId = ajena.Id, Role = rol, PrimaryParticipantContactId = cs[4].Id, ParticipantCode = '5',
				IsActiveParticipant = true)
		};
		insert ps;
	}

	static InsurancePolicy poliza(String nombre, Id cuentaId) {
		Datetime inicio = Datetime.now().addDays(-30);
		InsurancePolicy pol = new InsurancePolicy(Name = nombre, NameInsuredId = cuentaId, Status = 'Inicial', PremiumAmount = 1000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = inicio, ExpirationDate = inicio.addDays(365));
		pol.put('Ramo__c', 'GMM');
		pol.put('Moneda__c', 'MXN');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		return pol;
	}

	@isTest
	static void enviaALosTitularesDelCliente() {
		EnvioPlantillaCliente.Solicitud s = new EnvioPlantillaCliente.Solicitud();
		s.plantilla = PLANTILLA;
		s.cliente = 'Cliente Carta Test';
		s.ramo = 'GMM';
		s.remitente = 'info@avanzaseguro.com';
		s.resumenPara = 'resumen@test.com';
		s.resumenCopia = 'copia@test.com';
		Test.startTest();
		List<EnvioPlantillaCliente.Resultado> rs = EnvioPlantillaCliente.enviar(new List<EnvioPlantillaCliente.Solicitud>{ s });
		Test.stopTest();
		System.assertNotEquals(null, rs[0].procesoId, rs[0].mensaje);
		Task t = [SELECT Subject, Description, WhatId FROM Task WHERE Subject LIKE 'Envío de correos%' LIMIT 1];
		System.assertEquals([SELECT Id FROM Account WHERE Name = 'Cliente Carta Test'].Id, t.WhatId, 'En la cuenta del cliente');
		// Ana una vez (su dirección repetida y el genérico se omiten); ni la baja ni la póliza de otro cliente.
		System.assert(t.Description.contains('Omitidos (correo repetido o genérico): 2'), t.Description);
		System.assert(t.Description.contains('Enviados: 1') || t.Description.contains('No enviados: 1'), t.Description);
	}

	@isTest
	static void llenaLosMarcadores() {
		EmailTemplate t = [SELECT Id, Subject, HtmlValue, Body FROM EmailTemplate WHERE DeveloperName = :PLANTILLA];
		InsurancePolicyParticipant p = [
			SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantContact.FirstName,
				PrimaryParticipantContact.Name, PrimaryParticipantContact.Email, InsurancePolicyId, InsurancePolicy.Name,
				InsurancePolicy.NameInsured.Name
			FROM InsurancePolicyParticipant WHERE ParticipantCode = '1' AND InsurancePolicy.Name = 'POL-CARTA-1' LIMIT 1
		];
		Messaging.SingleEmailMessage m = EnvioPlantillaClienteBatch.mensaje(t, false, p);
		System.assertEquals('Ana, aviso', m.getSubject());
		System.assertEquals('Hola, Ana López Ruiz (POL-CARTA-1)', m.getPlainTextBody());
	}

	// Por Id de la cuenta: solo sus pólizas (y las de sus filiales); un texto que no es Id se toma como nombre.
	@isTest
	static void porIdDeLaCuenta() {
		Account filial = [SELECT Id FROM Account WHERE Name = 'Filial Carta Test'];
		System.assertEquals(filial.Id, EnvioPlantillaClienteBatch.idCuenta(filial.Id));
		System.assertEquals(null, EnvioPlantillaClienteBatch.idCuenta('Cliente Carta Test'));
		Test.startTest();
		EnvioPlantillaClienteBatch b = new EnvioPlantillaClienteBatch(PLANTILLA, filial.Id, 'GMM', null).conAviso('resumen@test.com', null);
		Database.executeBatch(b, EnvioPlantillaClienteBatch.LOTE);
		Test.stopTest();
		Task t = [SELECT Description, WhatId FROM Task WHERE Subject LIKE 'Envío de correos%' LIMIT 1];
		System.assertEquals(filial.Id, t.WhatId, 'En la cuenta indicada');
		System.assert(t.Description.contains('Cliente: Filial Carta Test'), t.Description);
		System.assert(t.Description.contains('Omitidos (correo repetido o genérico): 2'), t.Description);
	}

	@isTest
	static void conBotonesCreaLaRespuestaDeCadaCorreo() {
		EnvioPlantillaCliente.Solicitud s = new EnvioPlantillaCliente.Solicitud();
		s.plantilla = PLANTILLA_RESPUESTA;
		s.cliente = 'Cliente Carta Test';
		Test.startTest();
		EnvioPlantillaCliente.enviar(new List<EnvioPlantillaCliente.Solicitud>{ s });
		Test.stopTest();
		Task t = [SELECT Description FROM Task WHERE Subject LIKE 'Envío de correos%' LIMIT 1];
		System.assert(t.Description.contains('Respuestas a correos'), t.Description);
		List<Respuesta_Correo__c> rs = [
			SELECT Token__c, Poliza__r.Name, Cuenta__r.Name, Certificado__c, Plantilla__c, Respuesta__c FROM Respuesta_Correo__c
		];
		if (t.Description.contains('Enviados: 1')) {
			// Una por correo enviado (Ana), sin responder.
			System.assertEquals(1, rs.size());
			System.assertEquals(32, rs[0].Token__c.length());
			System.assertEquals('POL-CARTA-1', rs[0].Poliza__r.Name);
			System.assertEquals('Filial Carta Test', rs[0].Cuenta__r.Name);
			System.assertEquals('1', rs[0].Certificado__c);
			System.assertEquals(PLANTILLA_RESPUESTA, rs[0].Plantilla__c);
			System.assertEquals(null, rs[0].Respuesta__c);
		} else {
			// Sin envío de correos en la org de pruebas: la respuesta del correo que no salió se borra.
			System.assertEquals(0, rs.size(), t.Description);
		}
	}

	@isTest
	static void llenaLasLigasDeRespuesta() {
		EmailTemplate t = [SELECT Id, Subject, HtmlValue, Body FROM EmailTemplate WHERE DeveloperName = :PLANTILLA_RESPUESTA];
		InsurancePolicyParticipant p = [
			SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantContact.FirstName,
				PrimaryParticipantContact.Name, PrimaryParticipantContact.Email, InsurancePolicyId, InsurancePolicy.Name,
				InsurancePolicy.NameInsured.Name
			FROM InsurancePolicyParticipant WHERE ParticipantCode = '1' AND InsurancePolicy.Name = 'POL-CARTA-1' LIMIT 1
		];
		Map<String, String> ops = RespuestaCorreoController.opciones(new List<String>{ t.Body });
		Map<String, String> ligas = RespuestaCorreoController.ligas('https://sitio.test/empresas/RespuestaCorreo', 'abc', ops);
		Messaging.SingleEmailMessage m = EnvioPlantillaClienteBatch.mensaje(t, false, p, ligas);
		System.assertEquals('Contrata: https://sitio.test/empresas/RespuestaCorreo?t=abc&o=Contratar'
			+ ' Cancela: https://sitio.test/empresas/RespuestaCorreo?t=abc&o=Cancelar', m.getPlainTextBody());
	}

	@isTest
	static void sinPlantillaNoLanza() {
		EnvioPlantillaCliente.Solicitud s = new EnvioPlantillaCliente.Solicitud();
		s.plantilla = 'No_Existe_Test';
		s.cliente = 'Cliente Carta Test';
		List<EnvioPlantillaCliente.Resultado> rs = EnvioPlantillaCliente.enviar(new List<EnvioPlantillaCliente.Solicitud>{ s });
		System.assertEquals(null, rs[0].procesoId);
		System.assert(rs[0].mensaje.startsWith('No existe la plantilla'), rs[0].mensaje);
	}
}
