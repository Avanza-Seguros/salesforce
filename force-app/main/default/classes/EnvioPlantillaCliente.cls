/**
 *   @name: EnvioPlantillaCliente
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Acción para flujos (por ejemplo uno programado) que envía una plantilla de correo a los titulares
 *                 vigentes de las pólizas de un cliente: las de la cuenta con ese nombre o de sus filiales (cuenta padre).
 *                 El envío corre en segundo plano por lotes (EnvioPlantillaClienteBatch), porque un flujo no puede mandar
 *                 miles de correos en una sola transacción. No marca el correo del asegurado como enviado ni concluye
 *                 movimientos: es un aviso aparte de los correos de altas, bajas y cambios.
 */
public with sharing class EnvioPlantillaCliente {

	public class Solicitud {
		@InvocableVariable(label='Plantilla (nombre API)' required=true)
		public String plantilla;
		@InvocableVariable(label='Cliente (nombre de la cuenta o de su cuenta padre)' required=true
			description='Por ejemplo Foxconn: se envía a las pólizas de Foxconn y de sus filiales.')
		public String cliente;
		@InvocableVariable(label='Ramo de las pólizas (valor API, opcional)' description='Por ejemplo GMM. Vacío: todos los ramos.')
		public String ramo;
		@InvocableVariable(label='Remitente (dirección de toda la organización)')
		public String remitente;
	}

	public class Resultado {
		@InvocableVariable(label='Id del proceso en segundo plano')
		public Id procesoId;
		@InvocableVariable(label='Mensaje')
		public String mensaje;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Lanza un envío en segundo plano por cada solicitud.
	 * @param solicitudes: plantilla, cliente, ramo y remitente.
	 * @return Un resultado por solicitud (proceso lanzado o por qué no).
	 */
	@InvocableMethod(label='Enviar plantilla a los titulares de un cliente (en segundo plano)' category='Correo')
	public static List<Resultado> enviar(List<Solicitud> solicitudes) {
		List<Resultado> resultados = new List<Resultado>();
		for (Solicitud s : solicitudes) {
			Resultado r = new Resultado();
			if (String.isBlank(s.plantilla) || [SELECT COUNT() FROM EmailTemplate WHERE DeveloperName = :s.plantilla.trim()] == 0) {
				r.mensaje = 'No existe la plantilla ' + s.plantilla + '.';
			} else if (String.isBlank(s.cliente)) {
				r.mensaje = 'Falta el cliente.';
			} else {
				r.procesoId = Database.executeBatch(new EnvioPlantillaClienteBatch(s.plantilla.trim(), s.cliente.trim(),
					String.isBlank(s.ramo) ? null : s.ramo.trim(), String.isBlank(s.remitente) ? null : s.remitente.trim()),
					EnvioPlantillaClienteBatch.LOTE);
				r.mensaje = 'Envío lanzado en segundo plano.';
			}
			resultados.add(r);
		}
		return resultados;
	}
}
