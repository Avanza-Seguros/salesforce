/**
 *   @name: EnvioCorreoPlantillaTest
 *   @version: 1.0
 *   @creation date: 12/11/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de EnvioCorreoPlantilla.
 */
@isTest
private class EnvioCorreoPlantillaTest {

	private static final String PLANTILLA = 'Prueba_EnvioCorreoPlantilla_Test';
	private static final String PLANTILLA_RESPUESTA = 'Prueba_EnvioCorreoPlantilla_Resp_Test';

	@testSetup
	static void datos() {
		System.runAs(new User(Id = UserInfo.getUserId())) {
			insert new List<EmailTemplate>{
				new EmailTemplate(Name = 'Prueba envío', DeveloperName = PLANTILLA, TemplateType = 'text',
					FolderId = UserInfo.getUserId(), Subject = 'Póliza {!Contact.FirstName}', Body = 'Hola {!Contact.FirstName}',
					IsActive = true),
				new EmailTemplate(Name = 'Prueba respuesta', DeveloperName = PLANTILLA_RESPUESTA, TemplateType = 'text',
					FolderId = UserInfo.getUserId(), Subject = '{{NOMBRE}}, elige',
					Body = 'Contrata: {{LINK_RESPUESTA_CONTRATAR}} Cancela: {{LINK_RESPUESTA_CANCELAR}}', IsActive = true)
			};
		}
		Contact c = new Contact(FirstName = 'Ana', LastName = 'López', Email = 'ana.lopez@ejemplo.com');
		insert c;
		insert new ContentVersion(Title = 'poliza', PathOnClient = 'poliza.pdf', VersionData = Blob.valueOf('pdf'),
			FirstPublishLocationId = c.Id);
	}

	private static EnvioCorreoPlantilla.Solicitud solicitud(Contact c, String correo) {
		EnvioCorreoPlantilla.Solicitud s = new EnvioCorreoPlantilla.Solicitud();
		s.plantilla = PLANTILLA;
		s.destinatarioId = c.Id;
		s.registroId = c.Id;
		s.correo = correo;
		s.adjuntarArchivos = true;
		s.remitente = 'info@avanzaseguro.com';
		return s;
	}

	@isTest
	static void enviaUnaVezPorDireccion() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		Test.startTest();
		List<EnvioCorreoPlantilla.Resultado> rs = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{
			solicitud(c, 'ana.lopez@ejemplo.com'), solicitud(c, 'ANA.LOPEZ@ejemplo.com')
		});
		Integer correos = Limits.getEmailInvocations();
		Test.stopTest();
		System.assertEquals(2, rs.size());
		// Si la org permite enviar, la segunda solicitud (misma dirección) no vuelve a enviar.
		if (rs[0].enviado) {
			System.assertEquals(1, correos, 'Debe enviarse un solo correo');
			System.assert(rs[1].mensaje.startsWith('Ya se había enviado'), rs[1].mensaje);
		}
	}

	// Dos plantillas a la misma dirección en la misma transacción: se envían las dos.
	@isTest
	static void dosPlantillasALaMismaDireccion() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		EnvioCorreoPlantilla.Solicitud otra = solicitud(c, 'ana.lopez@ejemplo.com');
		otra.plantilla = PLANTILLA_RESPUESTA;
		Test.startTest();
		List<EnvioCorreoPlantilla.Resultado> rs = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{
			solicitud(c, 'ana.lopez@ejemplo.com'), otra
		});
		Integer correos = Limits.getEmailInvocations();
		Test.stopTest();
		if (rs[0].enviado && rs[1].enviado) {
			System.assertEquals(2, correos, 'Una por plantilla');
			System.assert(!rs[1].mensaje.startsWith('Ya se había enviado'), rs[1].mensaje);
		}
	}

	// Plantilla con botones de respuesta: crea el registro de la respuesta y manda la copia.
	@isTest
	static void conBotonesCreaLaRespuestaYMandaCopia() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		EnvioCorreoPlantilla.Solicitud s = solicitud(c, 'abraham@ejemplo.com');
		s.plantilla = PLANTILLA_RESPUESTA;
		s.adjuntarArchivos = false;
		s.copia = 'sergio@ejemplo.com, otro@ejemplo.com';
		Test.startTest();
		EnvioCorreoPlantilla.Resultado r = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ s })[0];
		Test.stopTest();
		List<Respuesta_Correo__c> rs = [SELECT Token__c, Correo__c, Plantilla__c, Contacto__c, Fecha_Envio__c FROM Respuesta_Correo__c];
		if (r.enviado) {
			System.assertEquals(1, rs.size(), r.mensaje);
			System.assertEquals('abraham@ejemplo.com', rs[0].Correo__c);
			System.assertEquals(PLANTILLA_RESPUESTA, rs[0].Plantilla__c);
			System.assertEquals(c.Id, rs[0].Contacto__c);
			System.assertEquals(32, rs[0].Token__c.length());
			System.assert(r.mensaje.contains('con copia a sergio@ejemplo.com, otro@ejemplo.com'), r.mensaje);
		} else {
			System.assertEquals(0, rs.size(), 'Si no sale el correo, su respuesta se borra: ' + r.mensaje);
		}
	}

	// Con Campaña de respuesta: versión general de la plantilla (sin nombre, liga general) y sin registro de respuesta.
	@isTest
	static void conCampanaMandaLaVersionGeneral() {
		RespuestaCorreoController.campanasPrueba = new Map<String, Campana_Respuesta__mdt>{
			'Prueba' => new Campana_Respuesta__mdt(DeveloperName = 'Prueba', MasterLabel = 'Prueba', Activa__c = true,
				Titulo_ES__c = 'Derecho de conversión', Titulo_EN__c = 'Conversion right')
		};
		EnvioCorreoPlantilla.Solicitud s = new EnvioCorreoPlantilla.Solicitud();
		s.plantilla = 'Derecho_Conversion_Luxoft_ES';
		s.campana = 'Prueba';
		s.correo = 'abraham@ejemplo.com';
		s.copia = 'sergio@ejemplo.com';
		s.remitente = 'info@avanzaseguro.com';
		Test.startTest();
		EnvioCorreoPlantilla.Resultado r = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ s })[0];
		Test.stopTest();
		System.assertEquals(0, [SELECT COUNT() FROM Respuesta_Correo__c], 'La liga general no crea respuesta al enviar');
		if (r.enviado) {
			System.assert(r.mensaje.contains('versión general con la liga de Prueba'), r.mensaje);
			System.assert(r.mensaje.contains('con copia a sergio@ejemplo.com'), r.mensaje);
		} else {
			System.assert(!r.mensaje.contains('No existe'), r.mensaje);
		}
		// Campaña que no existe: no envía y lo dice.
		s.campana = 'NoExiste';
		s.correo = 'otro@ejemplo.com';
		EnvioCorreoPlantilla.Resultado sin = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ s })[0];
		System.assertEquals(false, sin.enviado);
		System.assert(sin.mensaje.contains('No existe la campaña'), sin.mensaje);
	}

	@isTest
	static void respuestaYDirecciones() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		EnvioCorreoPlantilla.Solicitud s = solicitud(c, 'ana.lopez@ejemplo.com');
		Respuesta_Correo__c r = EnvioCorreoPlantilla.respuesta(s, 'ana.lopez@ejemplo.com');
		System.assertEquals(c.Id, r.Contacto__c);
		System.assertEquals(null, r.Poliza__c);
		System.assertEquals(PLANTILLA, r.Plantilla__c);
		System.assertEquals(new List<String>{ 'a@x.com', 'b@x.com', 'c@x.com' }, EnvioCorreoPlantilla.direcciones(' a@x.com, b@x.com;c@x.com '));
		System.assert(EnvioCorreoPlantilla.direcciones(null).isEmpty());
	}

	// Plantilla con marcadores {{...}}: se llenan con el contacto; sin marcadores no cambia.
	@isTest
	static void llenaLosMarcadores() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
		m.setSubject('{{NOMBRE}}, tu carta');
		m.setHtmlBody('<p>Hola, {{NOMBRE_ASEGURADO}}:</p><a href="mailto:x@y.com?subject={{NOMBRE_ASEGURADO_URL}}">x</a>{{OTRO}}');
		Test.startTest();
		EnvioCorreoPlantilla.conMarcadores(m, c.Id, null);
		Test.stopTest();
		System.assertEquals('Ana, tu carta', m.getSubject());
		System.assert(m.getHtmlBody().contains('Hola, Ana López:'), m.getHtmlBody());
		System.assert(m.getHtmlBody().contains('subject=Ana%20L'), m.getHtmlBody());
		System.assert(!m.getHtmlBody().contains('{{'), 'Sin marcadores sueltos');
		Messaging.SingleEmailMessage sin = new Messaging.SingleEmailMessage();
		sin.setSubject('Sin marcadores');
		EnvioCorreoPlantilla.conMarcadores(sin, c.Id, null);
		System.assertEquals('Sin marcadores', sin.getSubject());
	}

	@isTest
	static void usaElCorreoDelContactoYAdjuntaArchivos() {
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		System.assertEquals('ana.lopez@ejemplo.com', EnvioCorreoPlantilla.correoDestino(solicitud(c, null)));
		List<Id> versiones = new List<Id>();
		System.assertEquals(0, EnvioCorreoPlantilla.archivosDe(c.Id, versiones));
		System.assertEquals(1, versiones.size());
		EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ solicitud(c, null) });
	}

	@isTest
	static void sinCorreoNoEnvia() {
		Contact c = new Contact(LastName = 'Sin correo');
		insert c;
		EnvioCorreoPlantilla.Solicitud s = solicitud(c, null);
		List<EnvioCorreoPlantilla.Resultado> rs = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ s });
		System.assertEquals(false, rs[0].enviado);
		System.assertEquals('El destinatario no tiene correo.', rs[0].mensaje);

		EnvioCorreoPlantilla.Solicitud otra = solicitud(c, 'x@ejemplo.com');
		otra.plantilla = 'No_Existe_Plantilla_XYZ';
		rs = EnvioCorreoPlantilla.enviar(new List<EnvioCorreoPlantilla.Solicitud>{ otra });
		System.assertEquals(false, rs[0].enviado);
	}

	@isTest
	static void elBannerLlevaElRamoDelRegistro() {
		Account cuenta = DatosPruebaPolizas.createInsuredAccount();
		Opportunity autos = new Opportunity(Name = 'Ramo correo', AccountId = cuenta.Id, StageName = 'Gestion Comercial',
			CloseDate = Date.today().addDays(10), Agente_Relacionado__c = DatosPruebaPolizas.getOrCreateAgenteId(),
			Ramo__c = 'Automoviles');
		insert autos;
		String ramo = EnvioCorreoPlantilla.ramoDe(autos.Id);
		System.assertEquals('automóviles', ramo, 'El ramo de la oportunidad como se lee en el correo');
		String html = '<img alt="¡Bienvenido! A tu seguro de gastos médicos mayores">';
		System.assertEquals('<img alt="¡Bienvenido! A tu seguro de automóviles">', EnvioCorreoPlantilla.conRamo(html, ramo));
		System.assertEquals('<img alt="¡Bienvenido! A tu seguro">', EnvioCorreoPlantilla.conRamo(html, null), 'Sin ramo no se inventa uno');
		Contact c = [SELECT Id FROM Contact LIMIT 1];
		System.assertEquals(null, EnvioCorreoPlantilla.ramoDe(c.Id), 'Un registro sin ramo');
		System.assertEquals(null, EnvioCorreoPlantilla.ramoDe(null));
	}

	@isTest
	static void ponElTextoDeLaIAEnElDisenoDeLaPlantilla() {
		String plantilla = '<html><img src="banner.png"><div style="text-align: center;"><span>Apreciable %%Nombre del cliente%%</span></div>'
			+ '<div style="text-align: justify;"><span>Texto fijo de la plantilla.</span></div>'
			+ '<div style="text-align: center;"><span>Agradecemos tu confianza.</span></div><img src="pie.png"></html>';
		String html = EnvioCorreoPlantilla.enDisenoDePlantilla(plantilla, '<p>Hola, Ana:</p><table><tr><td>HDI</td></tr></table>');
		System.assert(html.contains('<p>Hola, Ana:</p><table><tr><td>HDI</td></tr></table>'), 'Lleva el texto de la IA');
		System.assert(!html.contains('Texto fijo de la plantilla'), 'Sin el texto fijo de la plantilla');
		System.assert(!html.contains('Apreciable'), 'Sin el saludo de la plantilla: la IA ya saluda');
		System.assert(html.contains('banner.png') && html.contains('pie.png') && html.contains('Agradecemos tu confianza.'),
			'Conserva el banner, el cierre y el pie de la plantilla');
		System.assertEquals(null, EnvioCorreoPlantilla.enDisenoDePlantilla('<p>Sin bloque</p>', '<p>Hola</p>'),
			'Sin el bloque de texto de la plantilla se usa el marco sencillo');
		System.assertEquals(null, EnvioCorreoPlantilla.enDisenoDePlantilla(null, '<p>Hola</p>'), 'Sin plantilla HTML');
	}
}
