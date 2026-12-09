/**
 * @creation date: 02/10/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Reglas de pólizas (InsurancePolicy): no puede haber dos pólizas con el mismo número (PolizaNumeroUnico)
 * y, si cambia el vencimiento, sus bienes de póliza pasan al nuevo fin de vigencia (BienVigencia). Es independiente
 * del trigger de cobranza (InsurancePolicyTrigger). Las pólizas con el mismo número y otra vigencia se ligan como
 * historial de vigencias (PolizaVigencias). Si cambia el número o el estado de la póliza, o se borra, se actualizan las
 * pólizas de seguro de los contactos asegurados (ContactoPolizas).
 */
trigger PolizaReglasTrigger on InsurancePolicy(
	before insert, before update, before delete, after insert, after update, after delete, after undelete
) {
	if (Trigger.isDelete) {
		if (Trigger.isBefore) { ContactoPolizas.antesDeBorrarPolizas(Trigger.oldMap.keySet()); }
		else { ContactoPolizas.despuesDeBorrarPolizas(); }
	} else if (Trigger.isUndelete) {
		ContactoPolizas.alRestaurarPolizas(Trigger.newMap.keySet());
	} else if (Trigger.isBefore) {
		PolizaNumeroUnico.asignarLlave(Trigger.new, Trigger.oldMap);
	} else {
		if (Trigger.isUpdate) {
			BienVigencia.alinearFinDeVigencia(Trigger.new, Trigger.oldMap);
			ContactoPolizas.alCambiarPolizas(Trigger.new, Trigger.oldMap);
		}
		PolizaVigencias.ligar(Trigger.new, Trigger.oldMap);
	}
}
