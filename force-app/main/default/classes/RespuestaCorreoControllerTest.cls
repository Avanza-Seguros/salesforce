/**
 *   @name: RespuestaCorreoControllerTest
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de RespuestaCorreoController: la página no guarda al abrirse, guarda al confirmar, deja el
 *                 historial si el asegurado cambia de opinión, rechaza ligas inválidas y arma las ligas del correo.
 *                 Liga general (07/12/2026): pide correo y nombre, manda la confirmación, no repite el correo, valida
 *                 dominio, robots y campañas cerradas; y la versión general de la plantilla (PlantillaRespuestaGeneral).
 */
@isTest
private class RespuestaCorreoControllerTest {

	private static final String CODIGO_PRUEBA = '0123456789abcdef0123456789abcdef';

	@testSetup
	static void datos() {
		Contact c = new Contact(FirstName = 'ANA', LastName = 'LÓPEZ', Email = 'ana@test.com');
		insert c;
		insert new Respuesta_Correo__c(Token__c = CODIGO_PRUEBA, Contacto__c = c.Id, Correo__c = 'ana@test.com',
			Plantilla__c = 'Derecho_Conversion_Luxoft_ES', Fecha_Envio__c = Datetime.now());
	}

	static RespuestaCorreoController abrir(String codigo, String opcion, String idioma) {
		PageReference pr = Page.RespuestaCorreo;
		if (codigo != null) { pr.getParameters().put('t', codigo); }
		if (opcion != null) { pr.getParameters().put('o', opcion); }
		if (idioma != null) { pr.getParameters().put('l', idioma); }
		Test.setCurrentPage(pr);
		return new RespuestaCorreoController();
	}

	static Respuesta_Correo__c respuesta() {
		return [SELECT Respuesta__c, Fecha_Respuesta__c, Historial__c FROM Respuesta_Correo__c WHERE Token__c = :CODIGO_PRUEBA];
	}

	@isTest
	static void abrirNoGuardaYConfirmarSi() {
		RespuestaCorreoController c = abrir(CODIGO_PRUEBA, 'Contratar', null);
		System.assertEquals('confirmar', c.estado);
		System.assertEquals('Hola, Ana', c.t.get('titulo'));
		System.assert(c.t.get('texto').contains('Contratar'), c.t.get('texto'));
		System.assertEquals(null, respuesta().Respuesta__c, 'Abrir la liga no guarda nada');

		c.confirmar();
		System.assertEquals('gracias', c.estado);
		Respuesta_Correo__c r = respuesta();
		System.assertEquals('Contratar', r.Respuesta__c);
		System.assertNotEquals(null, r.Fecha_Respuesta__c);
		System.assert(r.Historial__c.endsWith('· Contratar'), r.Historial__c);
	}

	@isTest
	static void cambiarDeOpinionDejaHistorial() {
		abrir(CODIGO_PRUEBA, 'contratar', null).confirmar();
		RespuestaCorreoController c = abrir(CODIGO_PRUEBA, 'CANCELAR', null);
		System.assert(c.t.get('previa').contains('Contratar'), 'Avisa la respuesta anterior: ' + c.t.get('previa'));
		c.confirmar();
		Respuesta_Correo__c r = respuesta();
		System.assertEquals('Cancelar', r.Respuesta__c);
		System.assertEquals(2, r.Historial__c.split('\n').size(), r.Historial__c);
	}

	@isTest
	static void enIngles() {
		RespuestaCorreoController c = abrir(CODIGO_PRUEBA, 'Contratar', 'en');
		System.assert(c.ingles);
		System.assertEquals('Hi, Ana', c.t.get('titulo'));
		System.assert(c.t.get('texto').contains('Sign up'), c.t.get('texto'));
		System.assertEquals('Confirm', c.t.get('boton'));
		System.assertNotEquals(null, c.logo);
	}

	@isTest
	static void ligasInvalidas() {
		System.assertEquals('invalida', abrir(null, null, null).estado);
		System.assertEquals('invalida', abrir('no-es-un-codigo', 'Contratar', null).estado);
		System.assertEquals('invalida', abrir('ffffffffffffffffffffffffffffffff', 'Contratar', null).estado, 'Código que no existe');
		RespuestaCorreoController c = abrir(CODIGO_PRUEBA, 'Otra', null);
		System.assertEquals('invalida', c.estado, 'Opción que no existe');
		c.confirmar();
		System.assertEquals(null, respuesta().Respuesta__c);
	}

	@isTest
	static void ligasDelCorreo() {
		Map<String, String> ops = RespuestaCorreoController.opciones(new List<String>{
			'<a href="{{LINK_RESPUESTA_CONTRATAR}}">', '{{ link_respuesta_cancelar }} {{LINK_RESPUESTA_OTRA}}', null });
		System.assertEquals(new Set<String>{ 'CONTRATAR', 'CANCELAR' }, ops.keySet(), 'Solo las opciones válidas');
		System.assert(RespuestaCorreoController.opciones(new List<String>{ 'Hola {{NOMBRE}}' }).isEmpty());

		String codigo = RespuestaCorreoController.nuevoCodigo();
		System.assertEquals(32, codigo.length());
		System.assertNotEquals(codigo, RespuestaCorreoController.nuevoCodigo());

		String base = RespuestaCorreoController.ligaBase();
		System.assert(base.startsWith('https://') && base.endsWith('/RespuestaCorreo'), base);
		Map<String, String> ligas = RespuestaCorreoController.ligas(base, codigo, ops);
		System.assertEquals(base + '?t=' + codigo + '&o=Contratar', ligas.get('LINK_RESPUESTA_CONTRATAR'));
		System.assertEquals(base + '?t=' + codigo + '&o=Cancelar', ligas.get('LINK_RESPUESTA_CANCELAR'));
	}

	// ---------- Liga general (correo que el cliente reenvía sin personalizar) ----------

	static void campanas() {
		RespuestaCorreoController.campanasPrueba = new Map<String, Campana_Respuesta__mdt>{
			'Prueba' => new Campana_Respuesta__mdt(DeveloperName = 'Prueba', MasterLabel = 'Prueba', Activa__c = true,
				Titulo_ES__c = 'Derecho de conversión', Titulo_EN__c = 'Conversion right', Remitente__c = 'info@avanzaseguro.com'),
			'Empresa' => new Campana_Respuesta__mdt(DeveloperName = 'Empresa', MasterLabel = 'Empresa', Activa__c = true,
				Titulo_ES__c = 'Derecho de conversión', Dominios__c = 'luxoft.com, @dxc.com'),
			'Cerrada' => new Campana_Respuesta__mdt(DeveloperName = 'Cerrada', MasterLabel = 'Cerrada', Activa__c = false)
		};
	}

	static RespuestaCorreoController general(String campana, String opcion, String idioma) {
		campanas();
		PageReference pr = Page.RespuestaCorreo;
		pr.getParameters().put('c', campana);
		if (opcion != null) { pr.getParameters().put('o', opcion); }
		if (idioma != null) { pr.getParameters().put('l', idioma); }
		Test.setCurrentPage(pr);
		return new RespuestaCorreoController();
	}

	static List<Respuesta_Correo__c> deCampana(String campana) {
		return [SELECT Token__c, Correo__c, Nombre_Indicado__c, Fecha_Solicitud__c, Respuesta__c, Historial__c
			FROM Respuesta_Correo__c WHERE Plantilla__c = :campana];
	}

	@isTest
	static void generalPideCorreoYMandaConfirmacion() {
		RespuestaCorreoController c = general('Prueba', 'Contratar', null);
		System.assertEquals('identificar', c.estado);
		System.assert(c.t.get('texto').contains('Contratar') && c.t.get('texto').contains('Derecho de conversión'), c.t.get('texto'));
		c.correo = '  Ana.Lopez@Luxoft.com ';
		c.nombre = 'ana   lópez pérez';
		c.solicitar();
		System.assertEquals(null, c.error);
		System.assertEquals('enviado', c.estado);
		System.assert(c.t.get('texto').contains('ana.lopez@luxoft.com'), c.t.get('texto'));
		System.assertEquals(1, Limits.getEmailInvocations(), 'Manda el correo de confirmación');

		List<Respuesta_Correo__c> rs = deCampana('Prueba');
		System.assertEquals(1, rs.size());
		System.assertEquals('ana.lopez@luxoft.com', rs[0].Correo__c);
		System.assertEquals('ana lópez pérez', rs[0].Nombre_Indicado__c);
		System.assertNotEquals(null, rs[0].Fecha_Solicitud__c);
		System.assertEquals(null, rs[0].Respuesta__c, 'La respuesta queda hasta confirmar desde el correo');
		System.assert(rs[0].Historial__c.contains('Pidió confirmar Contratar desde la liga general'), rs[0].Historial__c);

		// La liga del correo de confirmación: la misma página con el código de la respuesta.
		RespuestaCorreoController conf = abrir(rs[0].Token__c, 'Contratar', null);
		System.assertEquals('confirmar', conf.estado);
		System.assertEquals('Hola, Ana', conf.t.get('titulo'));
		conf.confirmar();
		Respuesta_Correo__c r = [SELECT Respuesta__c, Historial__c FROM Respuesta_Correo__c WHERE Token__c = :rs[0].Token__c];
		System.assertEquals('Contratar', r.Respuesta__c);
		System.assertEquals(2, r.Historial__c.split('\n').size(), r.Historial__c);
	}

	@isTest
	static void generalReutilizaYNoRepiteElCorreo() {
		RespuestaCorreoController c = general('Prueba', 'Contratar', null);
		c.correo = 'ana@luxoft.com';
		c.nombre = 'Ana López';
		c.solicitar();
		c.solicitar();
		System.assertEquals('enviado', c.estado);
		System.assertEquals(1, Limits.getEmailInvocations(), 'Dos clics seguidos no mandan dos correos');
		System.assertEquals(1, deCampana('Prueba').size());

		Respuesta_Correo__c r = deCampana('Prueba')[0];
		update new Respuesta_Correo__c(Id = [SELECT Id FROM Respuesta_Correo__c WHERE Token__c = :r.Token__c].Id,
			Fecha_Solicitud__c = Datetime.now().addMinutes(-RespuestaCorreoController.ESPERA_MINUTOS - 1));
		RespuestaCorreoController otra = general('Prueba', 'Cancelar', null);
		otra.correo = 'ANA@luxoft.com';
		otra.nombre = 'Ana López';
		otra.solicitar();
		System.assertEquals(2, Limits.getEmailInvocations());
		List<Respuesta_Correo__c> rs = deCampana('Prueba');
		System.assertEquals(1, rs.size(), 'El mismo correo usa la misma respuesta');
		System.assertEquals(r.Token__c, rs[0].Token__c);
		System.assertEquals(2, rs[0].Historial__c.split('\n').size(), rs[0].Historial__c);
	}

	@isTest
	static void generalValida() {
		RespuestaCorreoController c = general('Empresa', 'Cancelar', null);
		System.assert(c.t.get('nota').contains('@luxoft.com, @dxc.com'), c.t.get('nota'));
		c.nombre = 'Ana López';
		c.correo = 'no es correo';
		c.solicitar();
		System.assertEquals('identificar', c.estado);
		System.assertEquals('Escribe un correo válido.', c.error);
		c.correo = 'ana@gmail.com';
		c.solicitar();
		System.assert(c.error.contains('@luxoft.com'), c.error);
		c.correo = 'ana@mx.dxc.com';
		c.nombre = 'A';
		c.solicitar();
		System.assertEquals('Escribe tu nombre completo.', c.error);
		System.assertEquals(0, deCampana('Empresa').size());

		RespuestaCorreoController robot = general('Empresa', 'Cancelar', null);
		robot.correo = 'ana@luxoft.com';
		robot.nombre = 'Ana López';
		robot.trampa = 'http://spam';
		robot.solicitar();
		System.assertEquals('enviado', robot.estado);
		System.assertEquals(0, deCampana('Empresa').size(), 'Los robots no dejan registros');

		RespuestaCorreoController.maximoDiario = 0;
		RespuestaCorreoController lleno = general('Empresa', 'Cancelar', null);
		lleno.correo = 'ana@luxoft.com';
		lleno.nombre = 'Ana López';
		lleno.solicitar();
		System.assertEquals('identificar', lleno.estado);
		System.assert(lleno.error.contains('mañana'), lleno.error);
		System.assertEquals(0, Limits.getEmailInvocations());

		System.assertEquals('invalida', general('NoExiste', 'Contratar', null).estado);
		System.assertEquals('invalida', general('Prueba', 'Otra', null).estado);
		System.assertEquals('invalida', general('mal clave!', 'Contratar', null).estado);
		RespuestaCorreoController cerrada = general('Cerrada', 'Contratar', null);
		System.assertEquals('cerrada', cerrada.estado);
		cerrada.correo = 'ana@luxoft.com';
		cerrada.nombre = 'Ana López';
		cerrada.solicitar();
		System.assertEquals('cerrada', cerrada.estado);
		System.assertEquals(0, deCampana('Cerrada').size());
	}

	@isTest
	static void generalEnIngles() {
		RespuestaCorreoController c = general('Prueba', 'Contratar', 'en');
		System.assert(c.t.get('texto').contains('Sign up') && c.t.get('texto').contains('Conversion right'), c.t.get('texto'));
		System.assertEquals('Send', c.t.get('boton'));
		System.assertEquals('Your email', c.t.get('etqCorreo'));
		c.correo = 'x';
		c.nombre = 'Ann Smith';
		c.solicitar();
		System.assertEquals('Enter a valid email address.', c.error);
		c.correo = 'ann@luxoft.com';
		c.solicitar();
		System.assertEquals('Check your email', c.t.get('titulo'));
	}

	@isTest
	static void plantillaParaElCliente() {
		System.assertEquals('Hola:', PlantillaRespuestaGeneral.sinNombre('Hola, {{NOMBRE_ASEGURADO}}:'));
		System.assertEquals('Conoce tu derecho', PlantillaRespuestaGeneral.sinNombre('{{NOMBRE}}, conoce tu derecho'));
		System.assertEquals('Learn about it', PlantillaRespuestaGeneral.sinNombre('{{ nombre }}, learn about it'));

		campanas();
		String h = PlantillaRespuestaGeneral.generar('Derecho_Conversion_Luxoft_ES', 'Prueba');
		System.assert(!h.contains('{{'), 'Sin marcadores');
		System.assert(h.contains('Hola:'), 'Saludo sin nombre');
		System.assert(h.contains('/RespuestaCorreo?c=Prueba&o=Contratar'), 'Botón con la liga general');
		System.assert(h.contains('/RespuestaCorreo?c=Prueba&o=Cancelar'));
		String en = PlantillaRespuestaGeneral.generar('Derecho_Conversion_Luxoft_EN', 'Prueba');
		System.assert(en.contains('?c=Prueba&o=Contratar&amp;l=en'), 'En inglés conserva &l=en');

		PageReference pr = Page.RespuestaCorreoPlantilla;
		pr.getParameters().put('p', 'Derecho_Conversion_Luxoft_ES');
		pr.getParameters().put('c', 'Prueba');
		Test.setCurrentPage(pr);
		PlantillaRespuestaGeneral pg = new PlantillaRespuestaGeneral();
		System.assertEquals('text/html#Derecho_Conversion_Luxoft_ES.html', pg.tipo);
		System.assertEquals(h, pg.html);

		pr.getParameters().put('c', 'NoExiste');
		pg = new PlantillaRespuestaGeneral();
		System.assertEquals('text/html', pg.tipo);
		System.assert(pg.html.contains('No existe la campaña'), pg.html);
		pr.getParameters().put('c', 'Prueba');
		pr.getParameters().put('p', 'Confirmar_Respuesta_ES');
		System.assert(new PlantillaRespuestaGeneral().html.contains('no tiene botones'), 'Plantilla sin botones de respuesta');
		pr.getParameters().put('p', 'NoExiste');
		System.assert(new PlantillaRespuestaGeneral().html.contains('No existe la plantilla'));
	}
}
