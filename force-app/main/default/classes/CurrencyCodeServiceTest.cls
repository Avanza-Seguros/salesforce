/**
 *   @name: CurrencyCodeServiceTest
 *   @version: 1.0
 *   @creation date: 01/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida la tabla única de equivalencias de moneda.
 */
@IsTest
private class CurrencyCodeServiceTest {
	@IsTest
	static void eachWayOfWritingAPesoIsMxn() {
		for (
			String written : new List<String>{
				'MXN',
				' mxn ',
				'PESOS',
				'Pesos',
				'M.N.',
				'MXP',
				'Pesos mexicanos',
				'MONEDA NACIONAL',
				'NACIONAL'
			}
		) {
			Assert.areEqual('MXN', CurrencyCodeService.normalize(written), written);
		}
	}

	@IsTest
	static void eachWayOfWritingADollarIsUsd() {
		for (
			String written : new List<String>{
				'USD',
				'usd',
				'DLLS',
				'Dlls',
				'DLS',
				'Dólares',
				'DOLARES AMERICANOS',
				'dólar americano'
			}
		) {
			Assert.areEqual('USD', CurrencyCodeService.normalize(written), written);
		}
	}

	@IsTest
	static void udisAndMxvAreUdi() {
		for (String written : new List<String>{ 'UDI', 'udis', 'Udis', 'MXV' }) {
			Assert.areEqual('UDI', CurrencyCodeService.normalize(written), written);
		}
	}

	@IsTest
	static void anythingElseIsNotACurrency() {
		Assert.isNull(CurrencyCodeService.normalize(null));
		Assert.isNull(CurrencyCodeService.normalize('  '));
		Assert.isNull(CurrencyCodeService.normalize('EUR'));
		Assert.isNull(CurrencyCodeService.normalize('PESOS MINI, COOPER S'));
		Assert.isNull(CurrencyCodeService.normalize('Veces Salario'));
	}

	@IsTest
	static void comparesByCode() {
		Assert.isFalse(CurrencyCodeService.differ('PESOS', 'MXN'));
		Assert.isFalse(CurrencyCodeService.differ('MXV', 'UDI'));
		Assert.isTrue(CurrencyCodeService.differ('USD', 'MXN'));
		Assert.isTrue(
			CurrencyCodeService.differ('EUR', 'MXN'),
			'Una moneda desconocida no es la de la póliza'
		);
		Assert.isFalse(
			CurrencyCodeService.differ(null, 'MXN'),
			'Sin moneda no se puede decir que sea distinta'
		);
		Assert.isFalse(CurrencyCodeService.differ('USD', ''));
		Assert.areEqual('EUR', CurrencyCodeService.comparable(' eur '));
	}
}
