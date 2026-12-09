--[[

██╗  ██╗ ██████╗ ██╗    ██╗    ████████╗ ██████╗     ██╗███╗   ██╗███████╗████████╗ █████╗ ██╗     ██╗     
██║  ██║██╔═══██╗██║    ██║    ╚══██╔══╝██╔═══██╗    ██║████╗  ██║██╔════╝╚══██╔══╝██╔══██╗██║     ██║     
███████║██║   ██║██║ █╗ ██║       ██║   ██║   ██║    ██║██╔██╗ ██║███████╗   ██║   ███████║██║     ██║     
██╔══██║██║   ██║██║███╗██║       ██║   ██║   ██║    ██║██║╚██╗██║╚════██║   ██║   ██╔══██║██║     ██║     
██║  ██║╚██████╔╝╚███╔███╔╝       ██║   ╚██████╔╝    ██║██║ ╚████║███████║   ██║   ██║  ██║███████╗███████╗
╚═╝  ╚═╝ ╚═════╝  ╚══╝╚══╝        ╚═╝    ╚═════╝     ╚═╝╚═╝  ╚═══╝╚══════╝   ╚═╝   ╚═╝  ╚═╝╚══════╝╚══════╝
HOW TO INSTALL (Dialogue Skins)

This script will teach you how to install custom Dialogue 'Skins' into Dialogue Kit V2.5.
Skins are basically redesigns of the main 'DefaultDark' skin. Each skin has nearly the exact same properties but with some slight differences so that they appear different.

Installing a skin is easy! I'm going to pick 'Hotline' as the skin I want to install.

1.	Move the 'Hotline' Frame into DialogueKit.Skins
2.	Move 'Config' under your Script that runs the DialogueKit Module, then remove the old config. (You can have multiple config instances! Just make sure they both have different names.)
3.	Go into your Script that runs the DialogueKitModule (It might still be named 'TestPrompt')
4.	Go into your CreateDialogue function, change 'Config' to script.HotlineConfig
5.	Done!

]]--