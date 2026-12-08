/**
 *   @name: BanxicoHttpMock
 *   @version: 2.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Simula la API de series de Banxico en las pruebas. Responde dos días de dólar
 *                 (SF60653) y de UDI (SP68257); guarda las direcciones pedidas para comprobar los
 *                 rangos; puede devolver un día sin dato («N/E») o un error para una serie.
 */
@IsTest
global with sharing class BanxicoHttpMock implements HttpCalloutMock {
	global static List<String> endpoints = new List<String>();
	global static Set<String> failingSeries = new Set<String>();
	global static Boolean withMissingDay = false;

	global HttpResponse respond(HttpRequest req) {
		String endpoint = req.getEndpoint();
		endpoints.add(endpoint);
		HttpResponse res = new HttpResponse();
		res.setHeader('Content-Type', 'application/json');
		res.setStatusCode(200);

		for (String failing : failingSeries) {
			if (endpoint.contains(failing)) {
				res.setStatusCode(500);
				res.setBody('{"error":"Servicio no disponible"}');
				return res;
			}
		}

		String missing = withMissingDay
			? ',{"fecha":"03/01/2026","dato":"N/E"}'
			: '';
		if (endpoint.contains('SF60653')) {
			res.setBody(
				'{"bmx":{"series":[{"idSerie":"SF60653","datos":[' +
					'{"fecha":"01/01/2026","dato":"17.10"},' +
					'{"fecha":"02/01/2026","dato":"17.20"}' +
					missing +
					']}]}}'
			);
		} else if (endpoint.contains('SP68257')) {
			res.setBody(
				'{"bmx":{"series":[{"idSerie":"SP68257","datos":[' +
					'{"fecha":"01/01/2026","dato":"8.90"},' +
					'{"fecha":"02/01/2026","dato":"8.95"}' +
					missing +
					']}]}}'
			);
		} else {
			res.setStatusCode(404);
			res.setBody('{"error":"Serie no soportada en el simulador"}');
		}
		return res;
	}
}
