/**
 * @creation date: 09/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pólizas de seguro del contacto (Contact.Polizas_de_Seguro__c), para verlas en los resultados de
 * búsqueda de Contactos. Guarda los números de las pólizas (InsurancePolicy) donde el contacto es asegurado activo,
 * sin contar las canceladas ni las vencidas. Se recalcula al dar de alta, de baja, cambiar o borrar asegurados y al
 * cambiar el número o el estado de la póliza, o borrarla.
 * Los cambios chicos se guardan al momento; los grandes, en segundo plano por partes (Queueable), para no pasar los
 * límites de la operación que los originó.
 * Es without sharing porque es un dato calculado: debe quedar bien aunque quien mueve la póliza no pueda editar el
 * contacto.
 */
public without sharing class ContactoPolizas implements Queueable {

	/** Estados de póliza que ya no cuentan («Transcurrido» es el vencido de PROD). */
	static final Set<String> ESTADOS_FUERA = new Set<String>{
		'Cancelado', 'Vencido', 'Transcurrido', 'Rescindido', 'Revocado'
	};
	static final Integer LARGO_MAXIMO = 255;
	/** Contactos que se guardan por parte en segundo plano. */
	@TestVisible static Integer POR_PARTE = 200;

	/** Contactos de las pólizas que se están borrando (se leen antes de borrar y se recalculan después). */
	private static Set<Id> porBorrar = new Set<Id>();

	private List<Id> contactos;

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Recálculo en segundo plano de los contactos indicados.
	 * @param contactos: Ids de Contact
	 */
	public ContactoPolizas(Set<Id> contactos) {
		this.contactos = new List<Id>(contactos);
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Recalcula una parte de los contactos y encola el resto.
	 * @param contexto: contexto del Queueable
	 * @return void
	 */
	public void execute(QueueableContext contexto) {
		Set<Id> parte = new Set<Id>();
		Set<Id> resto = new Set<Id>();
		for (Id c : contactos) {
			if (parte.size() < POR_PARTE) { parte.add(c); } else { resto.add(c); }
		}
		recalcular(parte);
		if (!resto.isEmpty()) { System.enqueueJob(new ContactoPolizas(resto)); }
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Trigger de InsurancePolicyParticipant: recalcula los contactos afectados (el actual y, si cambió o
	 * se borró, el anterior). En una actualización solo si cambió el contacto, la póliza o la casilla «Activo».
	 * @param nuevos: Trigger.new (null al borrar)
	 * @param anteriores: Trigger.oldMap (null al crear o restaurar)
	 * @return void
	 */
	public static void alCambiarAsegurados(List<InsurancePolicyParticipant> nuevos,
		Map<Id, InsurancePolicyParticipant> anteriores) {
		Set<Id> afectados = new Set<Id>();
		if (nuevos != null) {
			for (InsurancePolicyParticipant p : nuevos) {
				InsurancePolicyParticipant antes = anteriores == null ? null : anteriores.get(p.Id);
				if (antes != null && antes.PrimaryParticipantContactId == p.PrimaryParticipantContactId
					&& antes.InsurancePolicyId == p.InsurancePolicyId && antes.IsActiveParticipant == p.IsActiveParticipant) {
					continue;
				}
				afectados.add(p.PrimaryParticipantContactId);
				if (antes != null) { afectados.add(antes.PrimaryParticipantContactId); }
			}
		} else if (anteriores != null) {
			for (InsurancePolicyParticipant p : anteriores.values()) { afectados.add(p.PrimaryParticipantContactId); }
		}
		actualizar(afectados);
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Trigger de InsurancePolicy (después de actualizar): si cambió el número o el estado de la póliza,
	 * recalcula los contactos de sus asegurados.
	 * @param nuevas: Trigger.new
	 * @param anteriores: Trigger.oldMap
	 * @return void
	 */
	public static void alCambiarPolizas(List<InsurancePolicy> nuevas, Map<Id, InsurancePolicy> anteriores) {
		Set<Id> polizas = new Set<Id>();
		for (InsurancePolicy p : nuevas) {
			InsurancePolicy antes = anteriores.get(p.Id);
			if (antes.Name != p.Name || ESTADOS_FUERA.contains(antes.Status) != ESTADOS_FUERA.contains(p.Status)) {
				polizas.add(p.Id);
			}
		}
		actualizar(contactosDe(polizas));
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Trigger de InsurancePolicy (antes de borrar): guarda los contactos de sus asegurados. Al borrar la
	 * póliza, sus asegurados se borran en cascada sin pasar por su trigger.
	 * @param polizas: Ids de las pólizas que se borran
	 * @return void
	 */
	public static void antesDeBorrarPolizas(Set<Id> polizas) {
		porBorrar.addAll(contactosDe(polizas));
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Trigger de InsurancePolicy (después de borrar): recalcula los contactos guardados antes de borrar.
	 * @return void
	 */
	public static void despuesDeBorrarPolizas() {
		Set<Id> afectados = porBorrar;
		porBorrar = new Set<Id>();
		actualizar(afectados);
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Trigger de InsurancePolicy (después de restaurar): recalcula los contactos de sus asegurados.
	 * @param polizas: Ids de las pólizas restauradas
	 * @return void
	 */
	public static void alRestaurarPolizas(Set<Id> polizas) {
		actualizar(contactosDe(polizas));
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Llena el campo de todos los contactos que son asegurados de alguna póliza (carga inicial o
	 * corrección). Se ejecuta a mano y trabaja en segundo plano.
	 * @return Id del trabajo, o null si no hay contactos
	 */
	public static Id llenarTodos() {
		Set<Id> todos = new Set<Id>();
		for (InsurancePolicyParticipant p : [
			SELECT PrimaryParticipantContactId FROM InsurancePolicyParticipant WHERE PrimaryParticipantContactId != null
		]) { todos.add(p.PrimaryParticipantContactId); }
		return todos.isEmpty() ? null : System.enqueueJob(new ContactoPolizas(todos));
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Recalcula el campo de los contactos indicados. Solo guarda los que cambian y un error en uno no
	 * detiene a los demás ni el guardado que lo originó.
	 * @param ids: Ids de Contact
	 * @return Número de contactos actualizados
	 */
	public static Integer recalcular(Set<Id> ids) {
		if (ids == null || ids.isEmpty()) { return 0; }
		Map<Id, Set<String>> numeros = new Map<Id, Set<String>>();
		for (InsurancePolicyParticipant p : [
			SELECT PrimaryParticipantContactId, InsurancePolicy.Name
			FROM InsurancePolicyParticipant
			WHERE PrimaryParticipantContactId IN :ids AND IsActiveParticipant = true
				AND InsurancePolicy.Status NOT IN :ESTADOS_FUERA
			ORDER BY InsurancePolicy.EffectiveDate DESC NULLS LAST, InsurancePolicy.Name
		]) {
			if (!numeros.containsKey(p.PrimaryParticipantContactId)) {
				numeros.put(p.PrimaryParticipantContactId, new Set<String>());
			}
			// Dos vigencias con el mismo número se muestran una sola vez.
			numeros.get(p.PrimaryParticipantContactId).add(p.InsurancePolicy.Name);
		}
		List<Contact> cambios = new List<Contact>();
		for (Contact c : [SELECT Id, Polizas_de_Seguro__c FROM Contact WHERE Id IN :ids]) {
			String texto = numeros.containsKey(c.Id)
				? String.join(new List<String>(numeros.get(c.Id)), ', ').abbreviate(LARGO_MAXIMO) : null;
			if (c.Polizas_de_Seguro__c != texto) { cambios.add(new Contact(Id = c.Id, Polizas_de_Seguro__c = texto)); }
		}
		if (cambios.isEmpty()) { return 0; }
		Database.DMLOptions opciones = new Database.DMLOptions();
		opciones.optAllOrNone = false;
		// Un posible duplicado no debe impedir que se guarde este dato calculado.
		opciones.DuplicateRuleHeader.allowSave = true;
		Integer guardados = 0;
		List<Database.SaveResult> resultados = Database.update(cambios, opciones);
		for (Integer i = 0; i < resultados.size(); i++) {
			if (resultados[i].isSuccess()) {
				guardados++;
			} else {
				System.debug(LoggingLevel.WARN, 'No se pudieron actualizar las pólizas del contacto ' + cambios[i].Id + ': '
					+ resultados[i].getErrors());
			}
		}
		return guardados;
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Recalcula al momento si son pocos contactos y a la operación le queda margen; si no, en segundo plano.
	 * @param ids: Ids de Contact (puede traer null)
	 * @return void
	 */
	private static void actualizar(Set<Id> ids) {
		ids.remove(null);
		if (ids.isEmpty()) { return; }
		Boolean conMargen = ids.size() <= POR_PARTE
			&& Limits.getDmlRows() + ids.size() < Limits.getLimitDmlRows() / 2
			&& Limits.getDmlStatements() < Limits.getLimitDmlStatements() / 2
			&& Limits.getQueries() < Limits.getLimitQueries() / 2
			&& Limits.getCpuTime() < Limits.getLimitCpuTime() / 2;
		if (!conMargen && Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
			System.enqueueJob(new ContactoPolizas(ids));
		} else {
			recalcular(ids);
		}
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Contactos de los asegurados de las pólizas indicadas.
	 * @param polizas: Ids de InsurancePolicy
	 * @return Ids de Contact
	 */
	private static Set<Id> contactosDe(Set<Id> polizas) {
		Set<Id> ids = new Set<Id>();
		if (polizas.isEmpty()) { return ids; }
		for (InsurancePolicyParticipant p : [
			SELECT PrimaryParticipantContactId FROM InsurancePolicyParticipant
			WHERE InsurancePolicyId IN :polizas AND PrimaryParticipantContactId != null
		]) { ids.add(p.PrimaryParticipantContactId); }
		return ids;
	}
}
