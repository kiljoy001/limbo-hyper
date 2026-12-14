# mkfile - limbo-hyper
#
# Inside Inferno:	mk install
# On the host:		make stage libs cmds tests

all:V: modules libs cmds

modules:V:
	@{cd module; mk install}

libs:V:
	@{cd appl/lib; mk install}

cmds:V:
	@{cd appl/cmd; mk install}

tests:V:
	@{cd t; mk all}

clean:V:
	@{cd appl/lib; mk clean}
	@{cd appl/cmd; mk clean}
	@{cd t; mk clean}
