# make: the testbed with every idea in ideas/. One object a file, so a new idea costs one short compile and a link.
DATA ?= /home/claude/work/testbed-data
NGSPICE ?= /home/claude/work/r4/oracle
MODEL ?= $(DATA)/model
BUILD ?= $(DATA)/build
KLU = $(NGSPICE)/build/src/maths/KLU/.libs/libKLU.a
FLAGS = -std=c++17 -O3 -march=native -fopenmp -ffp-contract=off -Wall -Wextra -Iengine -I$(NGSPICE)/ngspice-src/src/include/ngspice -I$(NGSPICE)/ngspice-src/src/maths/KLU -I$(NGSPICE)/build/src/include -I$(NGSPICE)/ngspice-src/src/include
ENGINE = $(patsubst engine/%.cpp,$(BUILD)/%.o,$(wildcard engine/*.cpp))
IDEAS = $(patsubst ideas/%.cpp,$(BUILD)/idea_%.o,$(wildcard ideas/*.cpp))

$(BUILD)/testbed: $(ENGINE) $(IDEAS) $(MODEL)/libmodel.so
	g++ -fopenmp -o $@ $(ENGINE) $(IDEAS) $(KLU) $(MODEL)/libmodel.so -Wl,-rpath,$(MODEL) -lm -ldl
$(BUILD)/%.o: engine/%.cpp $(wildcard engine/*.hpp) | $(BUILD)
	g++ $(FLAGS) -c $< -o $@
$(BUILD)/idea_%.o: ideas/%.cpp $(wildcard engine/*.hpp engine/wires/*.hpp engine/one/*.hpp) | $(BUILD)
	g++ $(FLAGS) -c $< -o $@
$(BUILD):
	mkdir -p $@
clean:
	rm -rf $(BUILD)
.PHONY: clean
