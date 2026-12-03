/**
 *   @name: PolicyCurrencyService
 *   @version: 1.0
 *   @creation date: 01/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Deja la moneda de la póliza en su código (MXN, USD o UDI) antes de guardarla, venga de donde
 *                 venga: el alta desde el PDF, la carga masiva o el canal de pólizas. Si al darla de alta no trae
 *                 una moneda reconocible, toma la de su oportunidad. Una póliza en Inicial o Vigente no se guarda
 *                 sin moneda, y ninguna se guarda con un texto que no sea una moneda.
 */
public with sharing class PolicyCurrencyService {
	public static final String ERROR_REQUIRED = 'La póliza necesita su moneda: Pesos (MXN), Dólares (USD) o UDI.';
	public static final String ERROR_UNKNOWN = 'La moneda «{0}» no se reconoce: elija Pesos (MXN), Dólares (USD) o UDI.';

	private static final Set<String> OPERATIONAL_STATUSES = new Set<String>{
		'Inicial',
		'Vigente'
	};

	/**
	 * @description: Normaliza y valida la moneda de las pólizas que se crean o a las que les cambia la moneda o
	 *               el estado. Las demás no se tocan: una actualización ajena a la moneda no debe fallar por ella.
	 * @param newPolicies: Pólizas del trigger.
	 * @param oldMap: Valores anteriores; null al crear.
	 */
	public static void apply(
		List<InsurancePolicy> newPolicies,
		Map<Id, InsurancePolicy> oldMap
	) {
		List<InsurancePolicy> toCheck = new List<InsurancePolicy>();
		Set<Id> opportunityIds = new Set<Id>();
		for (InsurancePolicy policy : newPolicies) {
			InsurancePolicy old = oldMap == null ? null : oldMap.get(policy.Id);
			Boolean isNew = old == null;
			if (
				!isNew &&
				policy.Moneda__c == old.Moneda__c &&
				policy.Status == old.Status
			) {
				continue;
			}
			toCheck.add(policy);
			String code = CurrencyCodeService.normalize(policy.Moneda__c);
			if (code != null) {
				policy.Moneda__c = code;
			} else if (isNew && policy.SourceOpportunityId != null) {
				opportunityIds.add(policy.SourceOpportunityId);
			}
		}
		if (toCheck.isEmpty()) {
			return;
		}

		Map<Id, String> codeByOpportunity = opportunityCurrencies(opportunityIds);
		for (InsurancePolicy policy : toCheck) {
			if (CurrencyCodeService.normalize(policy.Moneda__c) != null) {
				continue;
			}
			String fromOpportunity = policy.SourceOpportunityId == null
				? null
				: codeByOpportunity.get(policy.SourceOpportunityId);
			if (
				fromOpportunity != null &&
				(oldMap == null || !oldMap.containsKey(policy.Id))
			) {
				policy.Moneda__c = fromOpportunity;
			} else if (String.isNotBlank(policy.Moneda__c)) {
				policy.Moneda__c.addError(
					String.format(ERROR_UNKNOWN, new List<Object>{ policy.Moneda__c })
				);
			} else if (OPERATIONAL_STATUSES.contains(policy.Status)) {
				policy.Moneda__c.addError(ERROR_REQUIRED);
			}
		}
	}

	private static Map<Id, String> opportunityCurrencies(Set<Id> opportunityIds) {
		Map<Id, String> result = new Map<Id, String>();
		if (opportunityIds.isEmpty()) {
			return result;
		}
		for (Opportunity opp : [
			SELECT Id, Moneda__c
			FROM Opportunity
			WHERE Id IN :opportunityIds
		]) {
			// La oportunidad usa «Pesos», «Udis» y «Dlls»; sus otras unidades no son monedas de póliza.
			String code = CurrencyCodeService.normalize(opp.Moneda__c);
			if (code != null) {
				result.put(opp.Id, code);
			}
		}
		return result;
	}
}
