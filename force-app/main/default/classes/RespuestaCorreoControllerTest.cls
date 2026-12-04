/**
 *   @name: RespuestaCorreoControllerTest
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de RespuestaCorreoController: la página no guarda al abrirse, guarda al confirmar, deja el
 *                 historial si el asegurado cambia de opinión, rechaza ligas inválidas y arma las ligas del correo.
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
}
