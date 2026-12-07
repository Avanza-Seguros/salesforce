/**
 * @creation date: 07/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de EnvioPlantillaListaBatch (envío de una plantilla a un listado de correos con resumen).
 */
@isTest
private class EnvioPlantillaListaBatchTest {

	@isTest
	static void enviaAlListadoYDejaElResumen() {
		Account a = new Account(Name = 'Cuenta de prueba envío');
		insert a;
		List<String> correos = new List<String>{ 'uno@ejemplo.com', 'UNO@ejemplo.com ', '', null, 'dos@ejemplo.com' };
		EnvioPlantillaListaBatch b = new EnvioPlantillaListaBatch(a.Id, 'Derecho_Conversion_Luxoft_ES', 'Derecho_Conversion_Luxoft',
			'info@avanzaseguro.com', correos, 'Sin correo en el listado: Persona Uno').conAviso('aviso@ejemplo.com', 'copia@ejemplo.com; otra@ejemplo.com');
		Test.startTest();
		Database.executeBatch(b, EnvioPlantillaListaBatch.LOTE);
		Test.stopTest();
		List<Task> ts = [SELECT Subject, Description FROM Task WHERE WhatId = :a.Id];
		System.assertEquals(1, ts.size(), 'Queda una tarea con el resumen');
		System.assert(ts[0].Subject.startsWith('Envío de correos · Derecho_Conversion_Luxoft_ES'), ts[0].Subject);
		// Las direcciones vacías y repetidas se quitan: son 2.
		System.assert(ts[0].Description.contains('Correos en el envío: 2'), ts[0].Description);
		System.assert(ts[0].Description.contains('Sin correo en el listado: Persona Uno'), ts[0].Description);
	}

	@isTest
	static void resumenConEnviadosYErrores() {
		EnvioPlantillaListaBatch b = new EnvioPlantillaListaBatch(null, 'Plantilla', null, null, new List<String>{ 'a@ejemplo.com', 'b@ejemplo.com' }, null);
		b.enviadosA.add('a@ejemplo.com');
		b.errores.add('b@ejemplo.com: rebotó');
		String r = String.join(b.resumen(), '|');
		System.assert(r.contains('Enviados: 1'), r);
		System.assert(r.contains('Sin enviar: 1'), r);
		System.assert(r.contains('b@ejemplo.com: rebotó'), r);
		System.assert(r.contains('Enviados a:|a@ejemplo.com'), r);
		// Un lote que falla completo queda en los errores.
		Test.startTest();
		b.execute(null, new List<String>{ 'c@ejemplo.com' });
		Test.stopTest();
		System.assertEquals(3, b.errores.size() + b.enviadosA.size(), 'El correo del lote queda contado');
		System.assertEquals(new List<String>{ 'x@ejemplo.com', 'y@ejemplo.com' }, EnvioPlantillaListaBatch.direcciones(' x@ejemplo.com; y@ejemplo.com '));
		System.assertEquals(0, EnvioPlantillaListaBatch.direcciones(null).size());
	}
}
