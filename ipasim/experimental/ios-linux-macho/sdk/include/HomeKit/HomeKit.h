// From the public documentation (frameworks/System/HomeKit).
#ifndef HOMEKIT_H
#define HOMEKIT_H
#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
NS_ASSUME_NONNULL_BEGIN
@class HMAddAccessoryRequest, HMHomeManager, HMHome, HMRoom, HMZone, HMAccessory, HMAccessoryCategory, HMAccessoryProfile, HMService,
    HMCharacteristic, HMCharacteristicMetadata, HMAccessoryBrowser, HMServiceGroup, HMActionSet, HMAction,
    HMCharacteristicWriteAction, HMTrigger, HMTimerTrigger, HMUser, HMAccessControl, HMHomeAccessControl;
@protocol HMHomeDelegate, HMAccessoryDelegate, HMAccessoryBrowserDelegate, HMHomeManagerDelegate;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeLightbulb;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeOutlet;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeProgrammableSwitch;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeSwitch;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeFan;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirPurifier;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeThermostat;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirConditioner;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirDehumidifier;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirHeater;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirHumidifier;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeWindow;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeWindowCovering;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeDoor;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeDoorLock;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeGarageDoorOpener;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeVideoDoorbell;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeSensor;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeSecuritySystem;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeSprinkler;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeFaucet;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeShowerHead;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeBridge;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeRangeExtender;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAirPort;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeWiFiRouter;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeAudioReceiver;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeSpeaker;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeTelevision;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeTelevisionSetTopBox;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeTelevisionStreamingStick;
FOUNDATION_EXPORT NSString *const HMAccessoryCategoryTypeOther;
FOUNDATION_EXPORT NSString *const HMCharacteristicPropertyReadable;
FOUNDATION_EXPORT NSString *const HMCharacteristicPropertyWritable;
FOUNDATION_EXPORT NSString *const HMCharacteristicPropertyHidden;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentLightLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeHue;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeBrightness;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSaturation;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeColorTemperature;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeBatteryLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeChargingState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeContactState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeOutletInUse;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypePowerState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStatusLowBattery;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeOutputState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeInputEvent;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentTemperature;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetTemperature;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTemperatureUnits;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetHeatingCooling;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentHeatingCooling;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetHeaterCoolerState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentHeaterCoolerState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCoolingThreshold;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeHeatingThreshold;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentRelativeHumidity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetRelativeHumidity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentHumidifierDehumidifierState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetHumidifierDehumidifierState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeHumidifierThreshold;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeDehumidifierThreshold;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeAirQuality;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeAirParticulateDensity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeAirParticulateSize;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSmokeDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonDioxideDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonDioxideLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonDioxidePeakLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonMonoxideDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonMonoxideLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCarbonMonoxidePeakLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeNitrogenDioxideDensity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeOzoneDensity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypePM10Density;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypePM2_5Density;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSulphurDioxideDensity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeVolatileOrganicCompoundDensity;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentFanState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetFanState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeRotationDirection;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeRotationSpeed;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSwingMode;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentAirPurifierState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetAirPurifierState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeFilterLifeLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeFilterChangeIndication;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeFilterResetChangeIndication;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeWaterLevel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeValveType;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLeakDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentDoorState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetDoorState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentPosition;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetPosition;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypePositionState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStatusJammed;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeHoldPosition;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSlatType;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentSlatState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentHorizontalTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetHorizontalTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentVerticalTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetVerticalTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetTilt;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLockManagementAutoSecureTimeout;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLockManagementControlPoint;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLockMechanismLastKnownAction;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLockPhysicalControls;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeMotionDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentLockMechanismState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetLockMechanismState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeCurrentSecuritySystemState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeTargetSecuritySystemState;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeObstructionDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeOccupancyDetected;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSecuritySystemAlarmType;
FOUNDATION_EXPORT NSString *const HMCharacteristicPropertyRequiresAuthorizationData;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSupportedRTPConfiguration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeDigitalZoom;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeOpticalZoom;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeImageMirroring;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeImageRotation;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeNightVision;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStreamingStatus;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSupportedVideoStreamConfiguration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSupportedAudioStreamConfiguration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSelectedStreamConfiguration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSetupStreamEndpoint;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeAudioFeedback;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeVolume;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeMute;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeActive;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStatusTampered;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStatusFault;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeStatusActive;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeInUse;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeIsConfigured;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeRemainingDuration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSetDuration;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeProgramMode;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeName;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeIdentify;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeVersion;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLogs;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeAdminOnlyAccess;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeHardwareVersion;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSoftwareVersion;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLabelIndex;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeLabelNamespace;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeManufacturer;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeModel;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeFirmwareVersion;
FOUNDATION_EXPORT NSString *const HMCharacteristicTypeSerialNumber;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatBool;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatString;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatInt;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatFloat;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatUInt8;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatUInt16;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatUInt32;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatUInt64;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatData;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatTLV8;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatArray;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataFormatDictionary;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsPercentage;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsPartsPerMillion;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsCelsius;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsFahrenheit;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsSeconds;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsLux;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsMicrogramsPerCubicMeter;
FOUNDATION_EXPORT NSString *const HMCharacteristicMetadataUnitsArcDegree;
FOUNDATION_EXPORT NSString *const HMServiceTypeLightbulb;
FOUNDATION_EXPORT NSString *const HMServiceTypeLightSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeSwitch;
FOUNDATION_EXPORT NSString *const HMServiceTypeBattery;
FOUNDATION_EXPORT NSString *const HMServiceTypeOutlet;
FOUNDATION_EXPORT NSString *const HMServiceTypeStatefulProgrammableSwitch;
FOUNDATION_EXPORT NSString *const HMServiceTypeStatelessProgrammableSwitch;
FOUNDATION_EXPORT NSString *const HMServiceTypeAirPurifier;
FOUNDATION_EXPORT NSString *const HMServiceTypeAirQualitySensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeCarbonDioxideSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeCarbonMonoxideSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeSmokeSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeHeaterCooler;
FOUNDATION_EXPORT NSString *const HMServiceTypeTemperatureSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeThermostat;
FOUNDATION_EXPORT NSString *const HMServiceTypeFan;
FOUNDATION_EXPORT NSString *const HMServiceTypeFilterMaintenance;
FOUNDATION_EXPORT NSString *const HMServiceTypeHumidifierDehumidifier;
FOUNDATION_EXPORT NSString *const HMServiceTypeHumiditySensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeVentilationFan;
FOUNDATION_EXPORT NSString *const HMServiceTypeWindow;
FOUNDATION_EXPORT NSString *const HMServiceTypeWindowCovering;
FOUNDATION_EXPORT NSString *const HMServiceTypeSlats;
FOUNDATION_EXPORT NSString *const HMServiceTypeFaucet;
FOUNDATION_EXPORT NSString *const HMServiceTypeValve;
FOUNDATION_EXPORT NSString *const HMServiceTypeIrrigationSystem;
FOUNDATION_EXPORT NSString *const HMServiceTypeLeakSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeDoor;
FOUNDATION_EXPORT NSString *const HMServiceTypeDoorbell;
FOUNDATION_EXPORT NSString *const HMServiceTypeGarageDoorOpener;
FOUNDATION_EXPORT NSString *const HMServiceTypeLockManagement;
FOUNDATION_EXPORT NSString *const HMServiceTypeLockMechanism;
FOUNDATION_EXPORT NSString *const HMServiceTypeMotionSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeOccupancySensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeSecuritySystem;
FOUNDATION_EXPORT NSString *const HMServiceTypeContactSensor;
FOUNDATION_EXPORT NSString *const HMServiceTypeMicrophone;
FOUNDATION_EXPORT NSString *const HMServiceTypeSpeaker;
FOUNDATION_EXPORT NSString *const HMServiceTypeLabel;
FOUNDATION_EXPORT NSString *const HMServiceTypeAccessoryInformation;
FOUNDATION_EXPORT NSString *const HMActionSetTypeHomeArrival;
FOUNDATION_EXPORT NSString *const HMActionSetTypeHomeDeparture;
FOUNDATION_EXPORT NSString *const HMActionSetTypeSleep;
FOUNDATION_EXPORT NSString *const HMActionSetTypeWakeUp;
FOUNDATION_EXPORT NSString *const HMActionSetTypeUserDefined;
FOUNDATION_EXPORT NSString *const HMActionSetTypeTriggerOwned;
FOUNDATION_EXPORT NSString *const HMErrorDomain;
FOUNDATION_EXPORT NSString *const HMCharacteristicPropertySupportsEventNotification;
typedef NS_OPTIONS(NSUInteger, HMHomeManagerAuthorizationStatus) {
  HMHomeManagerAuthorizationStatusDetermined = 1 << 0, HMHomeManagerAuthorizationStatusRestricted = 1 << 1,
  HMHomeManagerAuthorizationStatusAuthorized = 1 << 2,
};
typedef NS_ENUM(NSUInteger, HMHomeHubState) {
  HMHomeHubStateNotAvailable, HMHomeHubStateConnected, HMHomeHubStateDisconnected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueChargingState) {
  HMCharacteristicValueChargingStateNone, HMCharacteristicValueChargingStateInProgress,
  HMCharacteristicValueChargingStateNotChargeable,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueContactState) {
  HMCharacteristicValueContactStateDetected, HMCharacteristicValueContactStateNone,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueBatteryStatus) {
  HMCharacteristicValueBatteryStatusNormal, HMCharacteristicValueBatteryStatusLow,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueInputEvent) {
  HMCharacteristicValueInputEventSinglePress, HMCharacteristicValueInputEventDoublePress,
  HMCharacteristicValueInputEventLongPress,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValuePowerModeSelection) {
  HMCharacteristicValuePowerModeSelectionShow, HMCharacteristicValuePowerModeSelectionHide,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTemperatureUnit) {
  HMCharacteristicValueTemperatureUnitCelsius, HMCharacteristicValueTemperatureUnitFahrenheit,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueHeatingCooling) {
  HMCharacteristicValueHeatingCoolingOff, HMCharacteristicValueHeatingCoolingHeat, HMCharacteristicValueHeatingCoolingCool,
  HMCharacteristicValueHeatingCoolingAuto,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentHeatingCooling) {
  HMCharacteristicValueCurrentHeatingCoolingOff, HMCharacteristicValueCurrentHeatingCoolingHeat,
  HMCharacteristicValueCurrentHeatingCoolingCool,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetHeaterCoolerState) {
  HMCharacteristicValueTargetHeaterCoolerStateAutomatic, HMCharacteristicValueTargetHeaterCoolerStateHeat,
  HMCharacteristicValueTargetHeaterCoolerStateCool,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentHeaterCoolerState) {
  HMCharacteristicValueCurrentHeaterCoolerStateInactive, HMCharacteristicValueCurrentHeaterCoolerStateIdle,
  HMCharacteristicValueCurrentHeaterCoolerStateHeating, HMCharacteristicValueCurrentHeaterCoolerStateCooling,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentHumidifierDehumidifierState) {
  HMCharacteristicValueCurrentHumidifierDehumidifierStateInactive, HMCharacteristicValueCurrentHumidifierDehumidifierStateIdle,
  HMCharacteristicValueCurrentHumidifierDehumidifierStateHumidifying,
  HMCharacteristicValueCurrentHumidifierDehumidifierStateDehumidifying,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetHumidifierDehumidifierState) {
  HMCharacteristicValueTargetHumidifierDehumidifierStateAutomatic,
  HMCharacteristicValueTargetHumidifierDehumidifierStateHumidify,
  HMCharacteristicValueTargetHumidifierDehumidifierStateDehumidify,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueAirQuality) {
  HMCharacteristicValueAirQualityUnknown, HMCharacteristicValueAirQualityExcellent, HMCharacteristicValueAirQualityGood,
  HMCharacteristicValueAirQualityFair, HMCharacteristicValueAirQualityInferior, HMCharacteristicValueAirQualityPoor,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueAirParticulateSize) {
  HMCharacteristicValueAirParticulateSize2_5, HMCharacteristicValueAirParticulateSize10,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueSmokeDetectionStatus) {
  HMCharacteristicValueSmokeDetectionStatusNone, HMCharacteristicValueSmokeDetectionStatusDetected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCarbonDioxideDetectionStatus) {
  HMCharacteristicValueCarbonDioxideDetectionStatusNotDetected, HMCharacteristicValueCarbonDioxideDetectionStatusDetected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCarbonMonoxideDetectionStatus) {
  HMCharacteristicValueCarbonMonoxideDetectionStatusNotDetected, HMCharacteristicValueCarbonMonoxideDetectionStatusDetected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentFanState) {
  HMCharacteristicValueCurrentFanStateInactive, HMCharacteristicValueCurrentFanStateIdle,
  HMCharacteristicValueCurrentFanStateActive,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetFanState) {
  HMCharacteristicValueTargetFanStateManual, HMCharacteristicValueTargetFanStateAutomatic,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueRotationDirection) {
  HMCharacteristicValueRotationDirectionClockwise, HMCharacteristicValueRotationDirectionCounterClockwise,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueSwingMode) {
  HMCharacteristicValueSwingModeDisabled, HMCharacteristicValueSwingModeEnabled,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentAirPurifierState) {
  HMCharacteristicValueCurrentAirPurifierStateInactive, HMCharacteristicValueCurrentAirPurifierStateIdle,
  HMCharacteristicValueCurrentAirPurifierStateActive,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetAirPurifierState) {
  HMCharacteristicValueTargetAirPurifierStateManual, HMCharacteristicValueTargetAirPurifierStateAutomatic,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueFilterChange) {
  HMCharacteristicValueFilterChangeNotNeeded, HMCharacteristicValueFilterChangeNeeded,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueValveType) {
  HMCharacteristicValueValveTypeGenericValve, HMCharacteristicValueValveTypeIrrigation,
  HMCharacteristicValueValveTypeShowerHead, HMCharacteristicValueValveTypeWaterFaucet,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueLeakStatus) {
  HMCharacteristicValueLeakStatusNone, HMCharacteristicValueLeakStatusDetected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueDoorState) {
  HMCharacteristicValueDoorStateOpen, HMCharacteristicValueDoorStateClosed, HMCharacteristicValueDoorStateOpening,
  HMCharacteristicValueDoorStateClosing, HMCharacteristicValueDoorStateStopped,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetDoorState) {
  HMCharacteristicValueTargetDoorStateOpen, HMCharacteristicValueTargetDoorStateClosed,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValuePositionState) {
  HMCharacteristicValuePositionStateClosing, HMCharacteristicValuePositionStateOpening, HMCharacteristicValuePositionStateStopped,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueJammedStatus) {
  HMCharacteristicValueJammedStatusNone, HMCharacteristicValueJammedStatusJammed,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueSlatType) {
  HMCharacteristicValueSlatTypeHorizontal, HMCharacteristicValueSlatTypeVertical,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentSlatState) {
  HMCharacteristicValueCurrentSlatStateStationary, HMCharacteristicValueCurrentSlatStateJammed,
  HMCharacteristicValueCurrentSlatStateOscillating,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueLockMechanismLastKnownAction) {
  HMCharacteristicValueLockMechanismLastKnownActionSecuredUsingPhysicalMovementInterior,
  HMCharacteristicValueLockMechanismLastKnownActionUnsecuredUsingPhysicalMovementInterior,
  HMCharacteristicValueLockMechanismLastKnownActionSecuredUsingPhysicalMovementExterior,
  HMCharacteristicValueLockMechanismLastKnownActionUnsecuredUsingPhysicalMovementExterior,
  HMCharacteristicValueLockMechanismLastKnownActionSecuredWithKeypad,
  HMCharacteristicValueLockMechanismLastKnownActionUnsecuredWithKeypad,
  HMCharacteristicValueLockMechanismLastKnownActionSecuredRemotely,
  HMCharacteristicValueLockMechanismLastKnownActionUnsecuredRemotely,
  HMCharacteristicValueLockMechanismLastKnownActionSecuredWithAutomaticSecureTimeout,
  HMCharacteristicValueLockMechanismLastKnownActionSecuredUsingPhysicalMovement,
  HMCharacteristicValueLockMechanismLastKnownActionUnsecuredUsingPhysicalMovement,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueLockPhysicalControlsState) {
  HMCharacteristicValueLockPhysicalControlsStateNotLocked, HMCharacteristicValueLockPhysicalControlsStateLocked,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueLockMechanismState) {
  HMCharacteristicValueLockMechanismStateUnsecured, HMCharacteristicValueLockMechanismStateSecured,
  HMCharacteristicValueLockMechanismStateJammed, HMCharacteristicValueLockMechanismStateUnknown,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetLockMechanismState) {
  HMCharacteristicValueTargetLockMechanismStateUnsecured, HMCharacteristicValueTargetLockMechanismStateSecured,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueRemoteKey) {
  HMCharacteristicValueRemoteKeyRewind, HMCharacteristicValueRemoteKeyFastForward, HMCharacteristicValueRemoteKeyNextTrack,
  HMCharacteristicValueRemoteKeyPreviousTrack, HMCharacteristicValueRemoteKeyArrowUp,
  HMCharacteristicValueRemoteKeyArrowDown, HMCharacteristicValueRemoteKeyArrowLeft, HMCharacteristicValueRemoteKeyArrowRight,
  HMCharacteristicValueRemoteKeySelect, HMCharacteristicValueRemoteKeyBack, HMCharacteristicValueRemoteKeyExit,
  HMCharacteristicValueRemoteKeyPlayPause, HMCharacteristicValueRemoteKeyPlay, HMCharacteristicValueRemoteKeyPause,
  HMCharacteristicValueRemoteKeyMenu, HMCharacteristicValueRemoteKeyInfo, HMCharacteristicValueRemoteKeyHome,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentSecuritySystemState) {
  HMCharacteristicValueCurrentSecuritySystemStateStayArm, HMCharacteristicValueCurrentSecuritySystemStateAwayArm,
  HMCharacteristicValueCurrentSecuritySystemStateNightArm, HMCharacteristicValueCurrentSecuritySystemStateDisarmed,
  HMCharacteristicValueCurrentSecuritySystemStateTriggered,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetSecuritySystemState) {
  HMCharacteristicValueTargetSecuritySystemStateStayArm, HMCharacteristicValueTargetSecuritySystemStateAwayArm,
  HMCharacteristicValueTargetSecuritySystemStateNightArm, HMCharacteristicValueTargetSecuritySystemStateDisarm,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueOccupancyStatus) {
  HMCharacteristicValueOccupancyStatusNotOccupied, HMCharacteristicValueOccupancyStatusOccupied,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueSecuritySystemAlarmType) {
  HMCharacteristicValueSecuritySystemAlarmTypeNoAlarm, HMCharacteristicValueSecuritySystemAlarmTypeUnknown,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueVolumeSelector) {
  HMCharacteristicValueVolumeSelectorVolumeIncrement, HMCharacteristicValueVolumeSelectorVolumeDecrement,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueVolumeControlType) {
  HMCharacteristicValueVolumeControlTypeNone, HMCharacteristicValueVolumeControlTypeRelative,
  HMCharacteristicValueVolumeControlTypeRelativeWithCurrent, HMCharacteristicValueVolumeControlTypeAbsolute,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueClosedCaptions) {
  HMCharacteristicValueClosedCaptionsDisabled, HMCharacteristicValueClosedCaptionsEnabled,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValuePictureMode) {
  HMCharacteristicValuePictureModeStandard, HMCharacteristicValuePictureModeMovie, HMCharacteristicValuePictureModeSport,
  HMCharacteristicValuePictureModeGame, HMCharacteristicValuePictureModePhoto, HMCharacteristicValuePictureModeVivid,
  HMCharacteristicValuePictureModeDark, HMCharacteristicValuePictureModeBright, HMCharacteristicValuePictureModeComputer,
  HMCharacteristicValuePictureModeNight, HMCharacteristicValuePictureModeCalibrated, HMCharacteristicValuePictureModeCustom1,
  HMCharacteristicValuePictureModeCustom2, HMCharacteristicValuePictureModeCustom3,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueActivationState) {
  HMCharacteristicValueActivationStateInactive, HMCharacteristicValueActivationStateActive,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTamperedStatus) {
  HMCharacteristicValueTamperedStatusNone, HMCharacteristicValueTamperedStatusTampered,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueStatusFault) {
  HMCharacteristicValueStatusFaultNoFault, HMCharacteristicValueStatusFaultGeneralFault,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueUsageState) {
  HMCharacteristicValueUsageStateNotInUse, HMCharacteristicValueUsageStateInUse,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueConfigurationState) {
  HMCharacteristicValueConfigurationStateNotConfigured, HMCharacteristicValueConfigurationStateConfigured,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueProgramMode) {
  HMCharacteristicValueProgramModeNotScheduled, HMCharacteristicValueProgramModeScheduled,
  HMCharacteristicValueProgramModeScheduleOverriddenToManual,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueWiFiSatelliteStatus) {
  HMCharacteristicValueWiFiSatelliteStatusUnknown, HMCharacteristicValueWiFiSatelliteStatusConnected,
  HMCharacteristicValueWiFiSatelliteStatusNotConnected,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetMediaState) {
  HMCharacteristicValueTargetMediaStatePlay, HMCharacteristicValueTargetMediaStatePause,
  HMCharacteristicValueTargetMediaStateStop,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueRouterStatus) {
  HMCharacteristicValueRouterStatusReady, HMCharacteristicValueRouterStatusNotReady,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentMediaState) {
  HMCharacteristicValueCurrentMediaStatePlaying, HMCharacteristicValueCurrentMediaStatePaused,
  HMCharacteristicValueCurrentMediaStateStopped, HMCharacteristicValueCurrentMediaStateUnknown,
  HMCharacteristicValueCurrentMediaStateLoading, HMCharacteristicValueCurrentMediaStateInterrupted,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueCurrentVisibilityState) {
  HMCharacteristicValueCurrentVisibilityStateShown, HMCharacteristicValueCurrentVisibilityStateHidden,
  HMCharacteristicValueCurrentVisibilityStateConnected, HMCharacteristicValueCurrentVisibilityStateAlwaysShown,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueTargetVisibilityState) {
  HMCharacteristicValueTargetVisibilityStateShow, HMCharacteristicValueTargetVisibilityStateHide,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueLabelNamespace) {
  HMCharacteristicValueLabelNamespaceDot, HMCharacteristicValueLabelNamespaceNumeral,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueInputDeviceType) {
  HMCharacteristicValueInputDeviceTypeOther, HMCharacteristicValueInputDeviceTypeTV,
  HMCharacteristicValueInputDeviceTypeRecording, HMCharacteristicValueInputDeviceTypeTuner,
  HMCharacteristicValueInputDeviceTypePlayback, HMCharacteristicValueInputDeviceTypeAudioSystem,
  HMCharacteristicValueInputDeviceTypeNone,
};
typedef NS_ENUM(NSInteger, HMCharacteristicValueInputSourceType) {
  HMCharacteristicValueInputSourceTypeOther, HMCharacteristicValueInputSourceTypeHomeScreen,
  HMCharacteristicValueInputSourceTypeTuner, HMCharacteristicValueInputSourceTypeHDMI,
  HMCharacteristicValueInputSourceTypeCompositeVideo, HMCharacteristicValueInputSourceTypeSVideo,
  HMCharacteristicValueInputSourceTypeComponentVideo, HMCharacteristicValueInputSourceTypeDVI,
  HMCharacteristicValueInputSourceTypeAirPlay, HMCharacteristicValueInputSourceTypeUSB,
  HMCharacteristicValueInputSourceTypeApplication,
};
typedef NS_ERROR_ENUM(HMErrorDomain, HMErrorCode) {
  HMErrorCodeUnexpectedError = -1, HMErrorCodeAlreadyExists = 1, HMErrorCodeNotFound, HMErrorCodeInvalidParameter,
  HMErrorCodeAccessoryNotReachable, HMErrorCodeReadOnlyCharacteristic, HMErrorCodeWriteOnlyCharacteristic,
  HMErrorCodeNotificationNotSupported, HMErrorCodeOperationTimedOut, HMErrorCodeAccessoryPoweredOff, HMErrorCodeAccessDenied,
  HMErrorCodeObjectAssociatedToAnotherHome, HMErrorCodeObjectNotAssociatedToAnyHome,
  HMErrorCodeObjectAlreadyAssociatedToHome, HMErrorCodeAccessoryIsBusy, HMErrorCodeOperationInProgress,
  HMErrorCodeAccessoryOutOfResources, HMErrorCodeInsufficientPrivileges, HMErrorCodeAccessoryPairingFailed,
  HMErrorCodeInvalidDataFormatSpecified, HMErrorCodeNilParameter, HMErrorCodeUnconfiguredParameter, HMErrorCodeInvalidClass,
  HMErrorCodeOperationCancelled, HMErrorCodeRoomForHomeCannotBeInZone, HMErrorCodeNoActionsInActionSet,
  HMErrorCodeNoRegisteredActionSets, HMErrorCodeMissingParameter, HMErrorCodeFireDateInPast,
  HMErrorCodeRoomForHomeCannotBeUpdated, HMErrorCodeActionInAnotherActionSet, HMErrorCodeObjectWithSimilarNameExistsInHome,
  HMErrorCodeHomeWithSimilarNameExists, HMErrorCodeRenameWithSimilarName, HMErrorCodeCannotRemoveNonBridgeAccessory,
  HMErrorCodeNameContainsProhibitedCharacters, HMErrorCodeNameDoesNotStartWithValidCharacters,
  HMErrorCodeUserIDNotEmailAddress, HMErrorCodeUserDeclinedAddingUser, HMErrorCodeUserDeclinedRemovingUser,
  HMErrorCodeUserDeclinedInvite, HMErrorCodeUserManagementFailed, HMErrorCodeRecurrenceTooSmall, HMErrorCodeInvalidValueType,
  HMErrorCodeValueLowerThanMinimum, HMErrorCodeValueHigherThanMaximum, HMErrorCodeStringLongerThanMaximum,
  HMErrorCodeHomeAccessNotAuthorized, HMErrorCodeOperationNotSupported, HMErrorCodeMaximumObjectLimitReached,
  HMErrorCodeAccessorySentInvalidResponse, HMErrorCodeStringShorterThanMinimum, HMErrorCodeGenericError,
  HMErrorCodeSecurityFailure, HMErrorCodeCommunicationFailure, HMErrorCodeMessageAuthenticationFailed,
  HMErrorCodeInvalidMessageSize, HMErrorCodeAccessoryDiscoveryFailed, HMErrorCodeClientRequestError,
  HMErrorCodeAccessoryResponseError, HMErrorCodeNameDoesNotEndWithValidCharacters, HMErrorCodeAccessoryIsBlocked,
  HMErrorCodeInvalidAssociatedServiceType, HMErrorCodeActionSetExecutionFailed, HMErrorCodeActionSetExecutionPartialSuccess,
  HMErrorCodeActionSetExecutionInProgress, HMErrorCodeAccessoryOutOfCompliance, HMErrorCodeDataResetFailure,
  HMErrorCodeNotificationAlreadyEnabled, HMErrorCodeRecurrenceMustBeOnSpecifiedBoundaries,
  HMErrorCodeDateMustBeOnSpecifiedBoundaries, HMErrorCodeCannotActivateTriggerTooFarInFuture, HMErrorCodeRecurrenceTooLarge,
  HMErrorCodeReadWritePartialSuccess, HMErrorCodeReadWriteFailure, HMErrorCodeNotSignedIntoiCloud,
  HMErrorCodeKeychainSyncNotEnabled, HMErrorCodeCloudDataSyncInProgress, HMErrorCodeNetworkUnavailable,
  HMErrorCodeAddAccessoryFailed, HMErrorCodeMissingEntitlement, HMErrorCodeCannotUnblockNonBridgeAccessory,
  HMErrorCodeDeviceLocked, HMErrorCodeCannotRemoveBuiltinActionSet, HMErrorCodeLocationForHomeDisabled,
  HMErrorCodeNotAuthorizedForLocationServices, HMErrorCodeReferToUserManual, HMErrorCodeInvalidOrMissingAuthorizationData,
  HMErrorCodeBridgedAccessoryNotReachable, HMErrorCodeNotAuthorizedForMicrophoneAccess, HMErrorCodeIncompatibleNetwork,
  HMErrorCodeNoHomeHub, HMErrorCodeIncompatibleHomeHub, HMErrorCodeIncompatibleAccessory,
  HMErrorCodeObjectWithSimilarNameExists = 95, HMErrorCodeOwnershipFailure, HMErrorCodeMaximumAccessoriesOfTypeInHome,
  HMErrorCodeWiFiCredentialGenerationFailed, HMErrorCodeEnterpriseNetworkNotSupported,
  HMErrorCodeTimedOutWaitingForAccessory, HMErrorCodeAccessoryCommunicationFailure, HMErrorCodeFailedToJoinNetwork,
  HMErrorCodeAccessoryIsSuspended, HMErrorCodePartialCommunicationFailure, HMErrorCodeHomeUpgradeRequired,
} NS_SWIFT_NAME(HMError);
typedef void (^HMErrorBlock)(NSError *_Nullable error);

@interface HMHomeManager : NSObject
@property (readonly) HMHomeManagerAuthorizationStatus authorizationStatus;
@property (nonatomic, copy, readonly) NSArray<HMHome *> *homes;
@property (nonatomic, weak, nullable) id<HMHomeManagerDelegate> delegate;
- (void)addHomeWithName:(NSString *)homeName
    completionHandler:(void (^)(HMHome *_Nullable home, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addHome(named:));
- (void)removeHome:(HMHome *)home completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)findVendorAccessoryWithHAPPublicKey:(NSData *)hapPublicKey
    completionHandler:(void (^)(HMAccessory *_Nullable , NSError *_Nullable ))completion
    NS_SWIFT_NAME(findVendorAccessory(hapPublicKey:completionHandler:));
@property (nonatomic, strong, readonly, nullable) HMHome *primaryHome;
- (void)updatePrimaryHome:(HMHome *)home completionHandler:(void (^)(NSError *_Nullable error))completion;
@end

@interface HMHome : NSObject
@property (nonatomic, weak, nullable) id<HMHomeDelegate> delegate;
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, readonly, getter=isPrimary) BOOL primary;
@property (nonatomic, copy, readonly) NSArray<HMRoom *> *rooms;
- (HMRoom *)roomForEntireHome;
- (void)addRoomWithName:(NSString *)roomName
    completionHandler:(void (^)(HMRoom *_Nullable room, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addRoom(named:));
- (void)removeRoom:(HMRoom *)room completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSArray<HMZone *> *zones;
- (void)addZoneWithName:(NSString *)zoneName
    completionHandler:(void (^)(HMZone *_Nullable zone, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addZone(named:));
- (void)removeZone:(HMZone *)zone completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSArray<HMAccessory *> *accessories;
- (void)addAndSetupAccessoriesWithCompletionHandler:(void (^)(NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addAndSetUpAccessories());
- (void)addAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)assignAccessory:(HMAccessory *)accessory toRoom:(HMRoom *)room
    completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, assign, readonly) BOOL supportsAddingNetworkRouter;
- (void)unblockAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *_Nullable error))completion;
- (nullable NSArray<HMService *> *)servicesWithTypes:(NSArray<NSString *> *)serviceTypes;
@property (nonatomic, copy, readonly) NSArray<HMServiceGroup *> *serviceGroups;
- (void)addServiceGroupWithName:(NSString *)serviceGroupName
    completionHandler:(void (^)(HMServiceGroup *_Nullable group, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addServiceGroup(named:));
- (void)removeServiceGroup:(HMServiceGroup *)group completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, readonly) HMHomeHubState homeHubState;
@property (nonatomic, copy, readonly) NSArray<HMActionSet *> *actionSets;
- (void)addActionSetWithName:(NSString *)actionSetName
    completionHandler:(void (^)(HMActionSet *_Nullable actionSet, NSError *_Nullable error))completion
    NS_SWIFT_ASYNC_NAME(addActionSet(named:));
- (void)removeActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)executeActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *_Nullable error))completion;
- (nullable HMActionSet *)builtinActionSetOfType:(NSString *)actionSetType;
@property (nonatomic, copy, readonly) NSArray<HMTrigger *> *triggers;
- (void)addTrigger:(HMTrigger *)trigger completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeTrigger:(HMTrigger *)trigger completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)manageUsersWithCompletionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, strong, readonly) HMUser *currentUser;
- (HMHomeAccessControl *)homeAccessControlForUser:(HMUser *)user;
@property (nonatomic, copy, readonly) NSArray<HMUser *> *users;
- (void)addUserWithCompletionHandler:(void (^)(HMUser *_Nullable user, NSError *_Nullable error))completion;
- (void)removeUser:(HMUser *)user completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSString *matterControllerID;
@end

@protocol HMHomeDelegate <NSObject>
@optional
- (void)homeDidUpdateName:(HMHome *)home;
- (void)home:(HMHome *)home didAddAccessory:(HMAccessory *)accessory;
- (void)home:(HMHome *)home didUpdateRoom:(HMRoom *)room forAccessory:(HMAccessory *)accessory;
- (void)home:(HMHome *)home didRemoveAccessory:(HMAccessory *)accessory;
- (void)home:(HMHome *)home didAddRoom:(HMRoom *)room;
- (void)home:(HMHome *)home didUpdateNameForRoom:(HMRoom *)room;
- (void)home:(HMHome *)home didAddRoom:(HMRoom *)room toZone:(HMZone *)zone;
- (void)home:(HMHome *)home didRemoveRoom:(HMRoom *)room fromZone:(HMZone *)zone;
- (void)home:(HMHome *)home didRemoveRoom:(HMRoom *)room;
- (void)home:(HMHome *)home didAddZone:(HMZone *)zone;
- (void)home:(HMHome *)home didUpdateNameForZone:(HMZone *)zone;
- (void)home:(HMHome *)home didRemoveZone:(HMZone *)zone;
- (void)home:(HMHome *)home didAddUser:(HMUser *)user;
- (void)home:(HMHome *)home didRemoveUser:(HMUser *)user;
- (void)homeDidUpdateAccessControlForCurrentUser:(HMHome *)home;
- (void)home:(HMHome *)home didUpdateHomeHubState:(HMHomeHubState)homeHubState;
- (void)homeDidUpdateSupportedFeatures:(HMHome *)home;
- (void)home:(HMHome *)home didAddServiceGroup:(HMServiceGroup *)group;
- (void)home:(HMHome *)home didUpdateNameForServiceGroup:(HMServiceGroup *)group;
- (void)home:(HMHome *)home didAddService:(HMService *)service toServiceGroup:(HMServiceGroup *)group;
- (void)home:(HMHome *)home didRemoveService:(HMService *)service fromServiceGroup:(HMServiceGroup *)group;
- (void)home:(HMHome *)home didRemoveServiceGroup:(HMServiceGroup *)group;
- (void)home:(HMHome *)home didAddActionSet:(HMActionSet *)actionSet;
- (void)home:(HMHome *)home didUpdateNameForActionSet:(HMActionSet *)actionSet;
- (void)home:(HMHome *)home didUpdateActionsForActionSet:(HMActionSet *)actionSet;
- (void)home:(HMHome *)home didRemoveActionSet:(HMActionSet *)actionSet;
- (void)home:(HMHome *)home didAddTrigger:(HMTrigger *)trigger;
- (void)home:(HMHome *)home didUpdateNameForTrigger:(HMTrigger *)trigger;
- (void)home:(HMHome *)home didUpdateTrigger:(HMTrigger *)trigger;
- (void)home:(HMHome *)home didRemoveTrigger:(HMTrigger *)trigger;
- (void)home:(HMHome *)home didEncounterError:(NSError *)error forAccessory:(HMAccessory *)accessory;
- (void)home:(HMHome *)home didUnblockAccessory:(HMAccessory *)accessory;
@end

@interface HMRoom : NSObject
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSArray<HMAccessory *> *accessories;
@end

@interface HMZone : NSObject
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSArray<HMRoom *> *rooms;
- (void)addRoom:(HMRoom *)room completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeRoom:(HMRoom *)room completionHandler:(void (^)(NSError *_Nullable error))completion;
@end

@interface HMAccessory : NSObject
@property (nonatomic, weak, nullable) id<HMAccessoryDelegate> delegate;
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSUUID *identifier;
@property (nonatomic, strong, readonly) HMAccessoryCategory *category;
@property (nonatomic, weak, readonly) HMRoom *room;
@property (copy, readonly) NSArray<HMAccessoryProfile *> *profiles;
@property (nonatomic, readonly, getter=isReachable) BOOL reachable;
@property (nonatomic, readonly, getter=isBlocked) BOOL blocked;
@property (readonly) BOOL supportsIdentify;
- (void)identifyWithCompletionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSArray<HMService *> *services;
@property (nonatomic, readonly, getter=isBridged) BOOL bridged;
@property (nonatomic, copy, readonly, nullable) NSArray<NSUUID *> *uniqueIdentifiersForBridgedAccessories;
@property (nonatomic, copy, readonly, nullable) NSArray<NSUUID *> *identifiersForBridgedAccessories;
@property (nonatomic, copy, readonly, nullable) NSString *firmwareVersion;
@property (nonatomic, copy, readonly, nullable) NSString *manufacturer;
@property (nonatomic, copy, readonly, nullable) NSString *model;
@property (nonatomic, copy, readonly) NSArray<HMAccessory *> *bridgedAccessories;
@property (nonatomic, weak, readonly, nullable) HMHome *home;
@property (nonatomic, readonly, getter=isVendorAccessory) BOOL vendorAccessory;
@property (nonatomic, copy, readonly, nullable) NSNumber *matterNodeID;
@property (nonatomic, copy, readonly, nullable) NSNumber *HAPInstanceID;
@end

@protocol HMAccessoryDelegate <NSObject>
@optional
- (void)accessoryDidUpdateName:(HMAccessory *)accessory;
- (void)accessoryDidUpdateReachability:(HMAccessory *)accessory;
- (void)accessoryDidUpdateServices:(HMAccessory *)accessory;
- (void)accessory:(HMAccessory *)accessory didUpdateNameForService:(HMService *)service;
- (void)accessory:(HMAccessory *)accessory service:(HMService *)service
    didUpdateValueForCharacteristic:(HMCharacteristic *)characteristic;
- (void)accessory:(HMAccessory *)accessory didUpdateAssociatedServiceTypeForService:(HMService *)service;
- (void)accessory:(HMAccessory *)accessory didAddProfile:(HMAccessoryProfile *)profile;
- (void)accessory:(HMAccessory *)accessory didRemoveProfile:(HMAccessoryProfile *)profile;
- (void)accessory:(HMAccessory *)accessory didUpdateFirmwareVersion:(NSString *)firmwareVersion;
@end

@interface HMAccessoryCategory : NSObject
@property (copy, readonly) NSString *categoryType;
@property (copy, readonly) NSString *localizedDescription;
@end

@interface HMAccessoryProfile : NSObject
@property (nonatomic, weak, readonly) HMAccessory *accessory;
@property (nonatomic, strong, readonly) NSArray<HMService *> *services;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@end

@interface HMService : NSObject
@property (nonatomic, copy, readonly) NSArray<HMCharacteristic *> *characteristics;
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSString *serviceType;
@property (nonatomic, copy, readonly) NSString *localizedDescription;
@property (nonatomic, readonly, getter=isPrimaryService) BOOL primaryService;
@property (nonatomic, readonly, getter=isUserInteractive) BOOL userInteractive;
@property (nonatomic, copy, readonly, nullable) NSString *associatedServiceType;
- (void)updateAssociatedServiceType:(nullable NSString *)serviceType
    completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSArray<HMService *> *linkedServices;
@property (nonatomic, weak, readonly) HMAccessory *accessory;
@property (nonatomic, copy, readonly, nullable) NSNumber *matterEndpointID;
@end

@interface HMCharacteristic : NSObject
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSString *localizedDescription;
@property (nonatomic, copy, readonly) NSArray<NSString *> *properties;
@property (nonatomic, copy, readonly) NSString *characteristicType;
@property (nonatomic, copy, readonly, nullable) id value;
- (void)readValueWithCompletionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)writeValue:(nullable id)value completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updateAuthorizationData:(nullable NSData *)data completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, strong, readonly, nullable) HMCharacteristicMetadata *metadata;
- (void)enableNotification:(BOOL)enable completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, readonly, getter=isNotificationEnabled) BOOL notificationEnabled;
@property (nonatomic, weak, readonly) HMService *service;
@end

@interface HMCharacteristicMetadata : NSObject
@property (nonatomic, copy, readonly, nullable) NSString *manufacturerDescription;
@property (nonatomic, copy, readonly, nullable) NSArray<NSNumber *> *validValues;
@property (nonatomic, readonly, nullable) NSNumber *minimumValue;
@property (nonatomic, readonly, nullable) NSNumber *maximumValue;
@property (nonatomic, readonly, nullable) NSNumber *stepValue;
@property (nonatomic, readonly, nullable) NSNumber *maxLength;
@property (nonatomic, copy, readonly, nullable) NSString *format;
@property (nonatomic, copy, readonly, nullable) NSString *units;
@end

@interface HMAccessoryBrowser : NSObject
@property (nonatomic, copy, readonly) NSArray<HMAccessory *> *discoveredAccessories;
- (void)startSearchingForNewAccessories;
- (void)stopSearchingForNewAccessories;
@property (nonatomic, weak, nullable) id<HMAccessoryBrowserDelegate> delegate;
@end

@protocol HMAccessoryBrowserDelegate <NSObject>
@optional
- (void)accessoryBrowser:(HMAccessoryBrowser *)browser didFindNewAccessory:(HMAccessory *)accessory;
- (void)accessoryBrowser:(HMAccessoryBrowser *)browser didRemoveNewAccessory:(HMAccessory *)accessory;
@end

@interface HMServiceGroup : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly) NSArray<HMService *> *services;
- (void)addService:(HMService *)service completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeService:(HMService *)service completionHandler:(void (^)(NSError *_Nullable error))completion;
@end

@interface HMActionSet : NSObject
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(HMErrorBlock)completion;
@property (nonatomic, copy, readonly) NSString *actionSetType;
@property (nonatomic, copy, readonly) NSSet<HMAction *> *actions;
- (void)addAction:(HMAction *)action completionHandler:(HMErrorBlock)completion;
- (void)removeAction:(HMAction *)action completionHandler:(HMErrorBlock)completion;
@property (nonatomic, readonly, getter=isExecuting) BOOL executing;
@property (nonatomic, copy, readonly, nullable) NSDate *lastExecutionDate;
@end

@interface HMAction : NSObject
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@end

@interface HMCharacteristicWriteAction<TargetValueType : id<NSCopying>> : HMAction
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic targetValue:(TargetValueType)targetValue;
@property (nonatomic, strong, readonly) HMCharacteristic *characteristic;
@property (nonatomic, copy, readonly) TargetValueType targetValue;
- (void)updateTargetValue:(TargetValueType)targetValue completionHandler:(void (^)(NSError *_Nullable error))completion;
@end

@interface HMTrigger : NSObject
@property (nonatomic, copy, readonly) NSString *name;
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
- (void)enable:(BOOL)enable completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly, nullable) NSDate *lastFireDate;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@property (nonatomic, copy, readonly) NSArray<HMActionSet *> *actionSets;
- (void)addActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *_Nullable error))completion;
@end

@interface HMTimerTrigger : HMTrigger
- (instancetype)initWithName:(NSString *)name fireDate:(NSDate *)fireDate recurrence:(nullable NSDateComponents *)recurrence
    NS_SWIFT_NAME(init(name:fireDate:recurrence:));
@property (nonatomic, copy, readonly) NSDate *fireDate;
- (void)updateFireDate:(NSDate *)fireDate completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly, nullable) NSDateComponents *recurrence;
- (void)updateRecurrence:(nullable NSDateComponents *)recurrence
    completionHandler:(void (^)(NSError *_Nullable error))completion;
- (instancetype)initWithName:(NSString *)name fireDate:(NSDate *)fireDate timeZone:(nullable NSTimeZone *)timeZone
    recurrence:(nullable NSDateComponents *)recurrence recurrenceCalendar:(nullable NSCalendar *)recurrenceCalendar;
@property (nonatomic, copy, readonly, nullable) NSTimeZone *timeZone;
- (void)updateTimeZone:(nullable NSTimeZone *)timeZone completionHandler:(void (^)(NSError *_Nullable error))completion;
@property (nonatomic, copy, readonly, nullable) NSCalendar *recurrenceCalendar;
@end

@interface HMUser : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
@end

@interface HMAccessControl : NSObject
@end

@interface HMHomeAccessControl : HMAccessControl
@property (nonatomic, readonly, getter=isAdministrator) BOOL administrator;
@end

@protocol HMHomeManagerDelegate <NSObject>
@optional
- (void)homeManagerDidUpdateHomes:(HMHomeManager *)manager;
- (void)homeManager:(HMHomeManager *)manager didAddHome:(HMHome *)home;
- (void)homeManager:(HMHomeManager *)manager didRemoveHome:(HMHome *)home;
- (void)homeManagerDidUpdatePrimaryHome:(HMHomeManager *)manager;
- (void)homeManager:(HMHomeManager *)manager didReceiveAddAccessoryRequest:(HMAddAccessoryRequest *)request;
- (void)homeManager:(HMHomeManager *)manager didUpdateAuthorizationStatus:(HMHomeManagerAuthorizationStatus)status;
@end

NS_ASSUME_NONNULL_END
#import <HomeKit/HMEvents.h>
#endif
