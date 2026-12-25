import IgnoredSources

print(internalCaller())
print(PublicAdder()(1, 4))
print(localCall())
print(Command.Named()(one: 1, two: 2))
print(lentCall())
