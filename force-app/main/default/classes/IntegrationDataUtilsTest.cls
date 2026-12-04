@isTest
public with sharing class IntegrationDataUtilsTest {
    @IsTest
    static void testParsingHelpers() {
        Date d = IntegrationDataUtils.parseDateDDMMYYYY('05/02/2026');
        Assert.areEqual(Date.newInstance(2026,2,5), d);

        Decimal val = IntegrationDataUtils.parseDecimal('17.3456');
        Assert.areEqual(17.3456, val);

        Assert.areEqual('', IntegrationDataUtils.safeString(null));
        Assert.areEqual('ABC', IntegrationDataUtils.safeString('ABC'));
    }

    @IsTest
    static void testEmptyValuesAndConversions() {
        Assert.isNull(IntegrationDataUtils.parseDateDDMMYYYY(''));
        Assert.isNull(IntegrationDataUtils.parseDateDDMMYYYY('00/00/0000'));
        Assert.isNull(IntegrationDataUtils.parseDecimal(' '));
        Assert.isNull(IntegrationDataUtils.toDateTime(null));
        Assert.areEqual(Date.newInstance(2026, 3, 1), IntegrationDataUtils.toDateTime(Date.newInstance(2026, 3, 1)).date());
        Assert.areEqual('120', IntegrationDataUtils.removeLeadingZeros('000120'));
        Assert.areEqual('', IntegrationDataUtils.removeLeadingZeros(null));
    }
}