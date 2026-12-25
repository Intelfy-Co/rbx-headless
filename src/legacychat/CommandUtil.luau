-- What a module in CommandModules returns: [KEY_COMMAND_PROCESSOR_TYPE] = when it runs,
-- and [KEY_PROCESSOR_FUNCTION] = a function(message, ChatWindow, ChatSettings) that
-- returns whether it took the message.
return {
	COMMAND_MODULES_VERSION = 1,
	KEY_COMMAND_PROCESSOR_TYPE = "ProcessorType",
	KEY_PROCESSOR_FUNCTION = "ProcessorFunction",
	IN_PROGRESS_MESSAGE_PROCESSOR = 0,
	COMPLETED_MESSAGE_PROCESSOR = 1,
}
