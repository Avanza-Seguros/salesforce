/**
 *   @name: ExchangeRateSchedulerTest
 *   @version: 2.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida que la carga diaria de tipos de cambio se programa dos veces al día y que,
 *                 al correr, lanza la carga.
 */
@IsTest
private class ExchangeRateSchedulerTest {
	@IsTest
	static void theDailyLoadIsScheduledTwice() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());
		Test.startTest();
		List<Id> jobIds = ExchangeRateScheduler.scheduleAs(
			'Prueba tipos de cambio (mañana)',
			'Prueba tipos de cambio (tarde)'
		);
		Test.stopTest();

		Map<Id, CronTrigger> jobs = new Map<Id, CronTrigger>(
			[
				SELECT CronJobDetail.Name, CronExpression
				FROM CronTrigger
				WHERE Id IN :jobIds
			]
		);
		Assert.areEqual(2, jobs.size());
		Set<String> crons = new Set<String>();
		for (CronTrigger job : jobs.values()) {
			crons.add(job.CronExpression);
		}
		Assert.isTrue(crons.contains(ExchangeRateScheduler.CRON_MORNING));
		Assert.isTrue(crons.contains(ExchangeRateScheduler.CRON_AFTERNOON));
	}

	@IsTest
	static void runningItLaunchesTheLoad() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());

		Test.startTest();
		new ExchangeRateScheduler().execute(null);
		Test.stopTest();

		Assert.isTrue(
			[SELECT COUNT() FROM Exchange_Rate_History__c] > 0,
			'La carga corrió y guardó los tipos'
		);
	}
}
