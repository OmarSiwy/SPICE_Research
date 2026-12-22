# The programs of this folder. `make` builds them into $MATRIX_DATA/build.
DATA ?= /home/claude/work/testbed-data-matrix
NGSPICE ?= /home/claude/work/r4/oracle
OUT = $(DATA)/build
ENGINE = ../../testbed/engine
KLU = $(NGSPICE)/build/src/maths/KLU/.libs/libKLU.a
INCLUDE = -I$(NGSPICE)/ngspice-src/src/include/ngspice -I$(NGSPICE)/ngspice-src/src/maths/KLU -I$(NGSPICE)/build/src/include -I$(NGSPICE)/ngspice-src/src/include
FLAGS = -std=c++17 -O3 -march=native -Wall -Wextra -I$(ENGINE) $(INCLUDE)
PROGRAMS = $(patsubst %.cpp,$(OUT)/%,$(wildcard *.cpp))

all: $(PROGRAMS) $(OUT)/kernels-unfused
$(OUT)/%: %.cpp common.hpp $(OUT)/fronts.o $(OUT)/klu.o $(OUT)/sparse_factor.o
	g++ $(FLAGS) -o $@ $< $(OUT)/fronts.o $(OUT)/klu.o $(OUT)/sparse_factor.o $(KLU) -lm -lpthread
$(OUT)/fronts.o: $(ENGINE)/fronts.cpp $(ENGINE)/fronts.hpp
	g++ $(FLAGS) -c -o $@ $<
$(OUT)/klu.o: $(ENGINE)/linear.cpp $(ENGINE)/linear.hpp
	g++ $(FLAGS) -c -o $@ $<
$(OUT)/kernels-unfused: kernels.cpp common.hpp $(ENGINE)/fronts.cpp $(OUT)/klu.o
	g++ $(FLAGS) -DFRONTS_NO_FUSED -ffp-contract=off -o $@ kernels.cpp $(ENGINE)/fronts.cpp $(OUT)/klu.o $(KLU) -lm
.PHONY: all
$(OUT)/sparse_factor.o: $(ENGINE)/sparse_factor.cpp $(ENGINE)/sparse_factor.hpp
	g++ $(FLAGS) -c -o $@ $<
