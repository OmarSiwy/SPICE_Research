"""Puts the testbed's folders on the path."""
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(here, "..", "..", "testbed"), os.path.join(here, "..", "..", "vs-ngspice")]
