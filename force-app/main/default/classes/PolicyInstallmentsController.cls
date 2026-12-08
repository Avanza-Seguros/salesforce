/**
 *   @name: PolicyInstallmentsController
 *   @version: 1.0
 *   @creation date: 20/07/2026
 *   @author: Javier Torres - Volestra
 *   @description: Controlador del componente que lista las cuotas de una poliza en la
 *                 pagina de InsurancePolicy. La relacion es de dos niveles
 *                 (InsurancePolicy -> PaymentPlan__c -> PaymentPlanInstallment__c), y
 *                 las listas relacionadas nativas solo muestran hijos directos, por eso
 *                 las cuotas se exponen con este controlador y un LWC en lugar de una
 *                 related list estandar.
 */
public with sharing class PolicyInstallmentsController {
	/**
	 * @creation date: 20/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Devuelve todas las cuotas de los planes de la poliza indicada,
	 *               ordenadas por vencimiento. Incluye de que recibo de la aseguradora viene
	 *               cada una y a cual reemplaza, que es lo que permite agruparlas, y en una
	 *               flotilla o colectiva el inciso (bien o persona) al que pertenece.
	 * @param policyId: Id de la InsurancePolicy.
	 * @return Lista de PaymentPlanInstallment__c con los campos de cobranza.
	 */
	@AuraEnabled(cacheable=true)
	public static List<PaymentPlanInstallment__c> getInstallmentsByPolicy(
		Id policyId
	) {
		if (policyId == null) {
			return new List<PaymentPlanInstallment__c>();
		}
		return [
			SELECT
				Id,
				Name,
				sequenceNumber__c,
				dueDate__c,
				periodStartDate__c,
				periodEndDate__c,
				expectedAmount__c,
				matchedAmount__c,
				outstandingAmount__c,
				matchedAmountMxn__c,
				outstandingAmountMxn__c,
				installmentStatus__c,
				daysOverdue__c,
				agingStatus__c,
				carrierReceiptNumber__c,
				carrierEndorsementNumber__c,
				carrierInstallmentNumber__c,
				isEstimated__c,
				replacesInstallment__c,
				matchedOn__c,
				matchedReceipt__c,
				matchedReceipt__r.Name,
				matchedReceipt__r.receiptDate__c,
				paymentPlan__c,
				paymentPlan__r.Name,
				paymentPlan__r.planStatus__c,
				paymentPlan__r.insurancePolicy__r.Status,
				paymentPlan__r.insurancePolicy__r.ExpirationDate,
				paymentPlan__r.insurancePolicy__r.CancellationDate,
				policyAsset__c,
				policyAsset__r.AssetCode,
				policyAsset__r.AssetName,
				policyAsset__r.IsActive,
				policyAsset__r.EffectiveToDate,
				policyAsset__r.Fecha_Baja__c,
				policyAsset__r.Motivo_Baja__c,
				policyAsset__r.CustomerProperty.Vin,
				policyParticipant__c,
				policyParticipant__r.ParticipantCode,
				policyParticipant__r.ParticipantName,
				policyParticipant__r.IsActiveParticipant,
				policyParticipant__r.EffectiveToDate,
				policyParticipant__r.Motivo_Baja__c
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__r.insurancePolicy__c = :policyId
			ORDER BY dueDate__c ASC NULLS LAST, sequenceNumber__c ASC
		];
	}

	/**
	 * @creation date: 03/12/2026
	 * @author: Javier Torres - Volestra
	 * @description: Tipo de cambio de hoy de una moneda («Tipo de cambio vigente»), para mostrar junto a los
	 *               totales en pesos.
	 * @param currencyCode: UDI o USD.
	 * @return Mapa con value (pesos por unidad) y rateDate (día del tipo); vacío en pesos o si no hay tipo.
	 */
	@AuraEnabled(cacheable=true)
	public static Map<String, Object> getTodayExchangeRate(String currencyCode) {
		Map<String, Object> result = new Map<String, Object>();
		ExchangeRateToday__c vigente = ExchangeRateToday__c.getOrgDefaults();
		if (vigente == null) {
			return result;
		}
		if (currencyCode == ExchangeRateService.UDI && vigente.UDI__c != null) {
			result.put('value', vigente.UDI__c);
			result.put('rateDate', vigente.UDIDate__c);
		} else if (
			currencyCode == ExchangeRateService.USD &&
			vigente.USD__c != null
		) {
			result.put('value', vigente.USD__c);
			result.put('rateDate', vigente.USDDate__c);
		}
		return result;
	}
}
