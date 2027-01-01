// The names of HomeKit's constants. A characteristic's and a service's type are the identifiers of the published HomeKit Accessory
// Protocol specification (non-commercial version, chapters 8 and 9). The television's and the router's are not in it and are left out:
// an app that uses one has a gap with its name.
#import <HomeKit/HomeKit.h>

#define HAP(name, number) NSString *const name = @#number "-0000-1000-8000-0026BB765291";

HAP(HMCharacteristicTypeCurrentLightLevel, 0000006B)
HAP(HMCharacteristicTypeHue, 00000013)
HAP(HMCharacteristicTypeBrightness, 00000008)
HAP(HMCharacteristicTypeSaturation, 0000002F)
HAP(HMCharacteristicTypeColorTemperature, 000000CE)
HAP(HMCharacteristicTypeBatteryLevel, 00000068)
HAP(HMCharacteristicTypeChargingState, 0000008F)
HAP(HMCharacteristicTypeContactState, 0000006A)
HAP(HMCharacteristicTypeOutletInUse, 00000026)
HAP(HMCharacteristicTypePowerState, 00000025)
HAP(HMCharacteristicTypeStatusLowBattery, 00000079)
HAP(HMCharacteristicTypeOutputState, 00000074)
HAP(HMCharacteristicTypeInputEvent, 00000073)
HAP(HMCharacteristicTypeCurrentTemperature, 00000011)
HAP(HMCharacteristicTypeTargetTemperature, 00000035)
HAP(HMCharacteristicTypeTemperatureUnits, 00000036)
HAP(HMCharacteristicTypeTargetHeatingCooling, 00000033)
HAP(HMCharacteristicTypeCurrentHeatingCooling, 0000000F)
HAP(HMCharacteristicTypeTargetHeaterCoolerState, 000000B2)
HAP(HMCharacteristicTypeCurrentHeaterCoolerState, 000000B1)
HAP(HMCharacteristicTypeCoolingThreshold, 0000000D)
HAP(HMCharacteristicTypeHeatingThreshold, 00000012)
HAP(HMCharacteristicTypeCurrentRelativeHumidity, 00000010)
HAP(HMCharacteristicTypeTargetRelativeHumidity, 00000034)
HAP(HMCharacteristicTypeCurrentHumidifierDehumidifierState, 000000B3)
HAP(HMCharacteristicTypeTargetHumidifierDehumidifierState, 000000B4)
HAP(HMCharacteristicTypeHumidifierThreshold, 000000CA)
HAP(HMCharacteristicTypeDehumidifierThreshold, 000000C9)
HAP(HMCharacteristicTypeAirQuality, 00000095)
HAP(HMCharacteristicTypeAirParticulateDensity, 00000064)
HAP(HMCharacteristicTypeAirParticulateSize, 00000065)
HAP(HMCharacteristicTypeSmokeDetected, 00000076)
HAP(HMCharacteristicTypeCarbonDioxideDetected, 00000092)
HAP(HMCharacteristicTypeCarbonDioxideLevel, 00000093)
HAP(HMCharacteristicTypeCarbonDioxidePeakLevel, 00000094)
HAP(HMCharacteristicTypeCarbonMonoxideDetected, 00000069)
HAP(HMCharacteristicTypeCarbonMonoxideLevel, 00000090)
HAP(HMCharacteristicTypeCarbonMonoxidePeakLevel, 00000091)
HAP(HMCharacteristicTypeNitrogenDioxideDensity, 000000C4)
HAP(HMCharacteristicTypeOzoneDensity, 000000C3)
HAP(HMCharacteristicTypePM10Density, 000000C7)
HAP(HMCharacteristicTypePM2_5Density, 000000C6)
HAP(HMCharacteristicTypeSulphurDioxideDensity, 000000C5)
HAP(HMCharacteristicTypeVolatileOrganicCompoundDensity, 000000C8)
HAP(HMCharacteristicTypeCurrentFanState, 000000AF)
HAP(HMCharacteristicTypeTargetFanState, 000000BF)
HAP(HMCharacteristicTypeRotationDirection, 00000028)
HAP(HMCharacteristicTypeRotationSpeed, 00000029)
HAP(HMCharacteristicTypeSwingMode, 000000B6)
HAP(HMCharacteristicTypeCurrentAirPurifierState, 000000A9)
HAP(HMCharacteristicTypeTargetAirPurifierState, 000000A8)
HAP(HMCharacteristicTypeFilterLifeLevel, 000000AB)
HAP(HMCharacteristicTypeFilterChangeIndication, 000000AC)
HAP(HMCharacteristicTypeFilterResetChangeIndication, 000000AD)
HAP(HMCharacteristicTypeWaterLevel, 000000B5)
HAP(HMCharacteristicTypeValveType, 000000D5)
HAP(HMCharacteristicTypeLeakDetected, 00000070)
HAP(HMCharacteristicTypeCurrentDoorState, 0000000E)
HAP(HMCharacteristicTypeTargetDoorState, 00000032)
HAP(HMCharacteristicTypeCurrentPosition, 0000006D)
HAP(HMCharacteristicTypeTargetPosition, 0000007C)
HAP(HMCharacteristicTypePositionState, 00000072)
HAP(HMCharacteristicTypeStatusJammed, 00000078)
HAP(HMCharacteristicTypeHoldPosition, 0000006F)
HAP(HMCharacteristicTypeSlatType, 000000C0)
HAP(HMCharacteristicTypeCurrentSlatState, 000000AA)
HAP(HMCharacteristicTypeCurrentHorizontalTilt, 0000006C)
HAP(HMCharacteristicTypeTargetHorizontalTilt, 0000007B)
HAP(HMCharacteristicTypeCurrentVerticalTilt, 0000006E)
HAP(HMCharacteristicTypeTargetVerticalTilt, 0000007D)
HAP(HMCharacteristicTypeCurrentTilt, 000000C1)
HAP(HMCharacteristicTypeTargetTilt, 000000C2)
HAP(HMCharacteristicTypeLockManagementAutoSecureTimeout, 0000001A)
HAP(HMCharacteristicTypeLockManagementControlPoint, 00000019)
HAP(HMCharacteristicTypeLockMechanismLastKnownAction, 0000001C)
HAP(HMCharacteristicTypeLockPhysicalControls, 000000A7)
HAP(HMCharacteristicTypeMotionDetected, 00000022)
HAP(HMCharacteristicTypeCurrentLockMechanismState, 0000001D)
HAP(HMCharacteristicTypeTargetLockMechanismState, 0000001E)
HAP(HMCharacteristicTypeCurrentSecuritySystemState, 00000066)
HAP(HMCharacteristicTypeTargetSecuritySystemState, 00000067)
HAP(HMCharacteristicTypeObstructionDetected, 00000024)
HAP(HMCharacteristicTypeOccupancyDetected, 00000071)
HAP(HMCharacteristicTypeSecuritySystemAlarmType, 0000008E)
HAP(HMCharacteristicTypeSupportedRTPConfiguration, 00000116)
HAP(HMCharacteristicTypeDigitalZoom, 0000011D)
HAP(HMCharacteristicTypeOpticalZoom, 0000011C)
HAP(HMCharacteristicTypeImageMirroring, 0000011F)
HAP(HMCharacteristicTypeImageRotation, 0000011E)
HAP(HMCharacteristicTypeNightVision, 0000011B)
HAP(HMCharacteristicTypeStreamingStatus, 00000120)
HAP(HMCharacteristicTypeSupportedVideoStreamConfiguration, 00000114)
HAP(HMCharacteristicTypeSupportedAudioStreamConfiguration, 00000115)
HAP(HMCharacteristicTypeSelectedStreamConfiguration, 00000117)
HAP(HMCharacteristicTypeSetupStreamEndpoint, 00000118)
HAP(HMCharacteristicTypeAudioFeedback, 00000005)
HAP(HMCharacteristicTypeVolume, 00000119)
HAP(HMCharacteristicTypeMute, 0000011A)
HAP(HMCharacteristicTypeActive, 000000B0)
HAP(HMCharacteristicTypeStatusTampered, 0000007A)
HAP(HMCharacteristicTypeStatusFault, 00000077)
HAP(HMCharacteristicTypeStatusActive, 00000075)
HAP(HMCharacteristicTypeInUse, 000000D2)
HAP(HMCharacteristicTypeIsConfigured, 000000D6)
HAP(HMCharacteristicTypeRemainingDuration, 000000D4)
HAP(HMCharacteristicTypeSetDuration, 000000D3)
HAP(HMCharacteristicTypeProgramMode, 000000D1)
HAP(HMCharacteristicTypeName, 00000023)
HAP(HMCharacteristicTypeIdentify, 00000014)
HAP(HMCharacteristicTypeVersion, 00000037)
HAP(HMCharacteristicTypeLogs, 0000001F)
HAP(HMCharacteristicTypeAdminOnlyAccess, 00000001)
HAP(HMCharacteristicTypeHardwareVersion, 00000053)
HAP(HMCharacteristicTypeSoftwareVersion, 00000054)
HAP(HMCharacteristicTypeLabelIndex, 000000CB)
HAP(HMCharacteristicTypeLabelNamespace, 000000CD)
HAP(HMCharacteristicTypeManufacturer, 00000020)
HAP(HMCharacteristicTypeModel, 00000021)
HAP(HMCharacteristicTypeFirmwareVersion, 00000052)
HAP(HMCharacteristicTypeSerialNumber, 00000030)
HAP(HMServiceTypeLightbulb, 00000043)
HAP(HMServiceTypeLightSensor, 00000084)
HAP(HMServiceTypeSwitch, 00000049)
HAP(HMServiceTypeBattery, 00000096)
HAP(HMServiceTypeOutlet, 00000047)
HAP(HMServiceTypeStatefulProgrammableSwitch, 00000088)
HAP(HMServiceTypeStatelessProgrammableSwitch, 00000089)
HAP(HMServiceTypeAirPurifier, 000000BB)
HAP(HMServiceTypeAirQualitySensor, 0000008D)
HAP(HMServiceTypeCarbonDioxideSensor, 00000097)
HAP(HMServiceTypeCarbonMonoxideSensor, 0000007F)
HAP(HMServiceTypeSmokeSensor, 00000087)
HAP(HMServiceTypeHeaterCooler, 000000BC)
HAP(HMServiceTypeTemperatureSensor, 0000008A)
HAP(HMServiceTypeThermostat, 0000004A)
HAP(HMServiceTypeFan, 00000040)
HAP(HMServiceTypeFilterMaintenance, 000000BA)
HAP(HMServiceTypeHumidifierDehumidifier, 000000BD)
HAP(HMServiceTypeHumiditySensor, 00000082)
HAP(HMServiceTypeVentilationFan, 000000B7)
HAP(HMServiceTypeWindow, 0000008B)
HAP(HMServiceTypeWindowCovering, 0000008C)
HAP(HMServiceTypeSlats, 000000B9)
HAP(HMServiceTypeFaucet, 000000D7)
HAP(HMServiceTypeValve, 000000D0)
HAP(HMServiceTypeIrrigationSystem, 000000CF)
HAP(HMServiceTypeLeakSensor, 00000083)
HAP(HMServiceTypeDoor, 00000081)
HAP(HMServiceTypeDoorbell, 00000121)
HAP(HMServiceTypeGarageDoorOpener, 00000041)
HAP(HMServiceTypeLockManagement, 00000044)
HAP(HMServiceTypeLockMechanism, 00000045)
HAP(HMServiceTypeMotionSensor, 00000085)
HAP(HMServiceTypeOccupancySensor, 00000086)
HAP(HMServiceTypeSecuritySystem, 0000007E)
HAP(HMServiceTypeContactSensor, 00000080)
HAP(HMServiceTypeMicrophone, 00000112)
HAP(HMServiceTypeSpeaker, 00000113)
HAP(HMServiceTypeLabel, 000000CC)
HAP(HMServiceTypeAccessoryInformation, 0000003E)

// The formats and units as the same specification spells them; it has none of array, dictionary, fahrenheit and the two of air.
NSString *const HMCharacteristicMetadataFormatBool = @"bool";
NSString *const HMCharacteristicMetadataFormatString = @"string";
NSString *const HMCharacteristicMetadataFormatInt = @"int";
NSString *const HMCharacteristicMetadataFormatFloat = @"float";
NSString *const HMCharacteristicMetadataFormatUInt8 = @"uint8";
NSString *const HMCharacteristicMetadataFormatUInt16 = @"uint16";
NSString *const HMCharacteristicMetadataFormatUInt32 = @"uint32";
NSString *const HMCharacteristicMetadataFormatUInt64 = @"uint64";
NSString *const HMCharacteristicMetadataFormatData = @"data";
NSString *const HMCharacteristicMetadataFormatTLV8 = @"tlv8";
NSString *const HMCharacteristicMetadataFormatArray = @"array";
NSString *const HMCharacteristicMetadataFormatDictionary = @"dictionary";
NSString *const HMCharacteristicMetadataUnitsPercentage = @"percentage";
NSString *const HMCharacteristicMetadataUnitsPartsPerMillion = @"ppm";
NSString *const HMCharacteristicMetadataUnitsCelsius = @"celsius";
NSString *const HMCharacteristicMetadataUnitsFahrenheit = @"fahrenheit";
NSString *const HMCharacteristicMetadataUnitsSeconds = @"seconds";
NSString *const HMCharacteristicMetadataUnitsLux = @"lux";
NSString *const HMCharacteristicMetadataUnitsMicrogramsPerCubicMeter = @"micrograms/m^3";
NSString *const HMCharacteristicMetadataUnitsArcDegree = @"arcdegrees";

// Their texts are not documented (UNDOCUMENTED): an app compares names. No accessory is ever here to have one.
NSString *const HMAccessoryCategoryTypeLightbulb = @"HMAccessoryCategoryTypeLightbulb";
NSString *const HMAccessoryCategoryTypeOutlet = @"HMAccessoryCategoryTypeOutlet";
NSString *const HMAccessoryCategoryTypeProgrammableSwitch = @"HMAccessoryCategoryTypeProgrammableSwitch";
NSString *const HMAccessoryCategoryTypeSwitch = @"HMAccessoryCategoryTypeSwitch";
NSString *const HMAccessoryCategoryTypeFan = @"HMAccessoryCategoryTypeFan";
NSString *const HMAccessoryCategoryTypeAirPurifier = @"HMAccessoryCategoryTypeAirPurifier";
NSString *const HMAccessoryCategoryTypeThermostat = @"HMAccessoryCategoryTypeThermostat";
NSString *const HMAccessoryCategoryTypeAirConditioner = @"HMAccessoryCategoryTypeAirConditioner";
NSString *const HMAccessoryCategoryTypeAirDehumidifier = @"HMAccessoryCategoryTypeAirDehumidifier";
NSString *const HMAccessoryCategoryTypeAirHeater = @"HMAccessoryCategoryTypeAirHeater";
NSString *const HMAccessoryCategoryTypeAirHumidifier = @"HMAccessoryCategoryTypeAirHumidifier";
NSString *const HMAccessoryCategoryTypeWindow = @"HMAccessoryCategoryTypeWindow";
NSString *const HMAccessoryCategoryTypeWindowCovering = @"HMAccessoryCategoryTypeWindowCovering";
NSString *const HMAccessoryCategoryTypeDoor = @"HMAccessoryCategoryTypeDoor";
NSString *const HMAccessoryCategoryTypeDoorLock = @"HMAccessoryCategoryTypeDoorLock";
NSString *const HMAccessoryCategoryTypeGarageDoorOpener = @"HMAccessoryCategoryTypeGarageDoorOpener";
NSString *const HMAccessoryCategoryTypeVideoDoorbell = @"HMAccessoryCategoryTypeVideoDoorbell";
NSString *const HMAccessoryCategoryTypeSensor = @"HMAccessoryCategoryTypeSensor";
NSString *const HMAccessoryCategoryTypeSecuritySystem = @"HMAccessoryCategoryTypeSecuritySystem";
NSString *const HMAccessoryCategoryTypeSprinkler = @"HMAccessoryCategoryTypeSprinkler";
NSString *const HMAccessoryCategoryTypeFaucet = @"HMAccessoryCategoryTypeFaucet";
NSString *const HMAccessoryCategoryTypeShowerHead = @"HMAccessoryCategoryTypeShowerHead";
NSString *const HMAccessoryCategoryTypeBridge = @"HMAccessoryCategoryTypeBridge";
NSString *const HMAccessoryCategoryTypeRangeExtender = @"HMAccessoryCategoryTypeRangeExtender";
NSString *const HMAccessoryCategoryTypeAirPort = @"HMAccessoryCategoryTypeAirPort";
NSString *const HMAccessoryCategoryTypeWiFiRouter = @"HMAccessoryCategoryTypeWiFiRouter";
NSString *const HMAccessoryCategoryTypeAudioReceiver = @"HMAccessoryCategoryTypeAudioReceiver";
NSString *const HMAccessoryCategoryTypeSpeaker = @"HMAccessoryCategoryTypeSpeaker";
NSString *const HMAccessoryCategoryTypeTelevision = @"HMAccessoryCategoryTypeTelevision";
NSString *const HMAccessoryCategoryTypeTelevisionSetTopBox = @"HMAccessoryCategoryTypeTelevisionSetTopBox";
NSString *const HMAccessoryCategoryTypeTelevisionStreamingStick = @"HMAccessoryCategoryTypeTelevisionStreamingStick";
NSString *const HMAccessoryCategoryTypeOther = @"HMAccessoryCategoryTypeOther";
NSString *const HMCharacteristicPropertyReadable = @"HMCharacteristicPropertyReadable";
NSString *const HMCharacteristicPropertyWritable = @"HMCharacteristicPropertyWritable";
NSString *const HMCharacteristicPropertyHidden = @"HMCharacteristicPropertyHidden";
NSString *const HMCharacteristicPropertyRequiresAuthorizationData = @"HMCharacteristicPropertyRequiresAuthorizationData";
NSString *const HMActionSetTypeHomeArrival = @"HMActionSetTypeHomeArrival";
NSString *const HMActionSetTypeHomeDeparture = @"HMActionSetTypeHomeDeparture";
NSString *const HMActionSetTypeSleep = @"HMActionSetTypeSleep";
NSString *const HMActionSetTypeWakeUp = @"HMActionSetTypeWakeUp";
NSString *const HMActionSetTypeUserDefined = @"HMActionSetTypeUserDefined";
NSString *const HMActionSetTypeTriggerOwned = @"HMActionSetTypeTriggerOwned";
NSString *const HMErrorDomain = @"HMErrorDomain";
NSString *const HMCharacteristicPropertySupportsEventNotification = @"HMCharacteristicPropertySupportsEventNotification";
